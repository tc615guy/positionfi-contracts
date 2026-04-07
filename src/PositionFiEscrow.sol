// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC1155} from "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import {ERC1155Holder} from "@openzeppelin/contracts/token/ERC1155/utils/ERC1155Holder.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {IPositionFiTypes} from "./interfaces/IPositionFiTypes.sol";
import {PositionFiRegistry} from "./PositionFiRegistry.sol";
import {PromissoryNote} from "./PromissoryNote.sol";
import {ObligationReceipt} from "./ObligationReceipt.sol";

/// @title PositionFiEscrow
/// @notice Core escrow contract: listings, loan execution, repayment, foreclosure, refinance.
contract PositionFiEscrow is IPositionFiTypes, ReentrancyGuard, ERC1155Holder {
    using SafeERC20 for IERC20;

    PositionFiRegistry public immutable registry;
    PromissoryNote public promissoryNote;
    ObligationReceipt public obligationReceipt;
    address public offersContract;

    uint256 public nextListingId = 1;
    uint256 public nextLoanId = 1;

    mapping(uint256 => Listing) public listings;
    mapping(uint256 => Loan) public loans;
    mapping(uint256 => uint256) public listingToActiveLoan;

    error NotOffersContract();
    error NotRegistryOwner();

    modifier onlyOffers() {
        if (msg.sender != offersContract) revert NotOffersContract();
        _;
    }

    modifier onlyRegistryOwner() {
        if (msg.sender != registry.owner()) revert NotRegistryOwner();
        _;
    }

    constructor(address _registry) {
        if (_registry == address(0)) revert ZeroAddress();
        registry = PositionFiRegistry(_registry);
    }

    function setNoteContracts(address _promissoryNote, address _obligationReceipt) external onlyRegistryOwner {
        require(address(promissoryNote) == address(0), "already set");
        promissoryNote = PromissoryNote(_promissoryNote);
        obligationReceipt = ObligationReceipt(_obligationReceipt);
    }

    function setOffersContract(address _offers) external onlyRegistryOwner {
        if (_offers == address(0)) revert ZeroAddress();
        offersContract = _offers;
    }

    // ════════════════════════════════════════════
    //  LISTINGS
    // ════════════════════════════════════════════

    function createListing(
        address collateralContract,
        uint256 tokenId,
        uint256 amount,
        address loanAsset,
        uint256 desiredPrincipal,
        uint256 maxRepayment,
        uint64 minDuration,
        uint64 maxDuration,
        bool allowPublicOffers
    ) external nonReentrant returns (uint256 listingId) {
        if (registry.newListingsPaused()) revert ProtocolPaused();
        if (!registry.supportedCollateralContracts(collateralContract)) revert UnsupportedCollateral();
        if (!registry.supportedLoanAssets(loanAsset)) revert UnsupportedLoanAsset();
        if (amount == 0) revert InvalidAmount();
        if (maxRepayment < desiredPrincipal) revert InvalidRepayment();
        if (maxDuration == 0 || minDuration > maxDuration) revert InvalidDuration();

        listingId = nextListingId++;

        IERC1155(collateralContract).safeTransferFrom(msg.sender, address(this), tokenId, amount, "");

        listings[listingId] = Listing({
            id: listingId,
            creator: msg.sender,
            collateral: CollateralPosition(collateralContract, tokenId, amount),
            loanAsset: loanAsset,
            desiredPrincipal: desiredPrincipal,
            maxRepayment: maxRepayment,
            minDuration: minDuration,
            maxDuration: maxDuration,
            createdAt: uint64(block.timestamp),
            active: true,
            collateralDeposited: true,
            allowPublicOffers: allowPublicOffers
        });

        emit ListingCreated(
            listingId, msg.sender, collateralContract, tokenId, amount,
            loanAsset, desiredPrincipal, maxRepayment, minDuration, maxDuration
        );
    }

    function cancelListing(uint256 listingId) external nonReentrant {
        Listing storage listing = listings[listingId];
        if (listing.creator != msg.sender) revert NotListingCreator();
        if (!listing.active) revert ListingNotActive();
        if (listingToActiveLoan[listingId] != 0) revert ListingAlreadyHasLoan();

        listing.active = false;

        CollateralPosition memory col = listing.collateral;
        IERC1155(col.collateralContract).safeTransferFrom(
            address(this), msg.sender, col.tokenId, col.amount, ""
        );

        emit ListingCancelled(listingId);
    }

    // ════════════════════════════════════════════
    //  LOAN EXECUTION
    // ════════════════════════════════════════════

    function startLoan(
        uint256 listingId,
        address lender,
        uint256 principal,
        uint256 repaymentAmount,
        uint64 duration
    ) external nonReentrant onlyOffers returns (uint256 loanId) {
        Listing storage listing = listings[listingId];
        if (!listing.active) revert ListingNotActive();
        if (listingToActiveLoan[listingId] != 0) revert ListingAlreadyHasLoan();
        if (!listing.collateralDeposited) revert CollateralNotDeposited();

        loanId = nextLoanId++;

        uint256 lenderNoteId = promissoryNote.mint(lender, loanId);

        uint256 borrowerReceiptId;
        if (registry.obligationReceiptsEnabled()) {
            borrowerReceiptId = obligationReceipt.mint(listing.creator, loanId);
        }

        uint64 maturity = uint64(block.timestamp) + duration;

        loans[loanId] = Loan({
            id: loanId,
            listingId: listingId,
            collateral: listing.collateral,
            borrower: listing.creator,
            loanAsset: listing.loanAsset,
            principal: principal,
            repaymentAmount: repaymentAmount,
            startTime: uint64(block.timestamp),
            maturity: maturity,
            lenderNoteId: lenderNoteId,
            borrowerReceiptId: borrowerReceiptId,
            status: LoanStatus.Active
        });

        listingToActiveLoan[listingId] = loanId;
        listing.active = false;

        emit PromissoryNoteMinted(lenderNoteId, loanId, lender);
        if (borrowerReceiptId != 0) {
            emit ObligationReceiptMinted(borrowerReceiptId, loanId, listing.creator);
        }
        emit LoanStarted(
            loanId, listingId, listing.creator, lender,
            principal, repaymentAmount, maturity,
            lenderNoteId, borrowerReceiptId
        );
    }

    // ════════════════════════════════════════════
    //  REPAYMENT
    // ════════════════════════════════════════════

    function repayLoan(uint256 loanId) external nonReentrant {
        Loan storage loan = loans[loanId];
        if (loan.status != LoanStatus.Active) revert LoanNotActive();

        _requireBorrowerOrReceiptHolder(loan);

        loan.status = LoanStatus.Repaid;
        listingToActiveLoan[loan.listingId] = 0;

        _distributeRepayment(loan);

        address collateralRecipient = _collateralRecipient(loan);
        CollateralPosition memory col = loan.collateral;
        IERC1155(col.collateralContract).safeTransferFrom(
            address(this), collateralRecipient, col.tokenId, col.amount, ""
        );

        _burnNotes(loan);

        emit LoanRepaid(loanId, msg.sender, loan.repaymentAmount);
    }

    function _distributeRepayment(Loan storage loan) internal {
        uint256 interest = loan.repaymentAmount - loan.principal;
        uint256 protocolFee = (interest * registry.successFeeBps()) / 10000;
        uint256 lenderProceeds = loan.repaymentAmount - protocolFee;

        address lenderNoteHolder = promissoryNote.ownerOf(loan.lenderNoteId);

        IERC20(loan.loanAsset).safeTransferFrom(msg.sender, lenderNoteHolder, lenderProceeds);
        if (protocolFee > 0) {
            IERC20(loan.loanAsset).safeTransferFrom(msg.sender, registry.treasury(), protocolFee);
        }
    }

    // ════════════════════════════════════════════
    //  FORECLOSURE
    // ════════════════════════════════════════════

    function foreclose(uint256 loanId) external nonReentrant {
        Loan storage loan = loans[loanId];
        if (loan.status != LoanStatus.Active) revert LoanNotActive();
        if (block.timestamp < loan.maturity) revert LoanNotMatured();

        address noteHolder = promissoryNote.ownerOf(loan.lenderNoteId);
        if (msg.sender != noteHolder) revert NotLenderNoteHolder();

        loan.status = LoanStatus.Foreclosed;
        listingToActiveLoan[loan.listingId] = 0;

        CollateralPosition memory col = loan.collateral;
        IERC1155(col.collateralContract).safeTransferFrom(
            address(this), noteHolder, col.tokenId, col.amount, ""
        );

        _burnNotes(loan);

        emit LoanForeclosed(loanId, noteHolder);
    }

    // ════════════════════════════════════════════
    //  REFINANCE
    // ════════════════════════════════════════════

    struct RefinanceParams {
        uint256 oldLoanId;
        address newLender;
        uint256 newPrincipal;
        uint256 newRepaymentAmount;
        uint64 newDuration;
    }

    function refinance(
        uint256 oldLoanId,
        address newLender,
        uint256 newPrincipal,
        uint256 newRepaymentAmount,
        uint64 newDuration
    ) external nonReentrant onlyOffers returns (uint256 newLoanId) {
        RefinanceParams memory p = RefinanceParams(
            oldLoanId, newLender, newPrincipal, newRepaymentAmount, newDuration
        );
        return _executeRefinance(p);
    }

    function _executeRefinance(RefinanceParams memory p) internal returns (uint256 newLoanId) {
        Loan storage oldLoan = loans[p.oldLoanId];
        if (oldLoan.status != LoanStatus.Active) revert LoanNotActive();

        uint256 borrowerCashback = _settleOldLoan(oldLoan, p.newPrincipal);
        newLoanId = _createRefinancedLoan(oldLoan, p);

        emit LoanRefinanced(p.oldLoanId, newLoanId, 0, p.newLender, p.newPrincipal, borrowerCashback);
    }

    /// @dev Settlement distributes exactly newPrincipal (what the Offers contract holds):
    ///  refinanceFee = newPrincipal * refinanceFeeBps / 10000
    ///  effectivePrincipal = newPrincipal - refinanceFee
    ///  require(effectivePrincipal >= oldRepayment)
    ///  borrowerCashback = effectivePrincipal - oldRepayment
    ///  old lender gets (oldRepayment - successFee), treasury gets (successFee + refinanceFee)
    function _settleOldLoan(
        Loan storage oldLoan,
        uint256 newPrincipal
    ) internal returns (uint256 borrowerCashback) {
        uint256 refinanceFee = (newPrincipal * registry.refinanceFeeBps()) / 10000;
        uint256 effectivePrincipal = newPrincipal - refinanceFee;

        if (effectivePrincipal < oldLoan.repaymentAmount) revert InsufficientRefinancePrincipal();

        uint256 interest = oldLoan.repaymentAmount - oldLoan.principal;
        uint256 successFee = (interest * registry.successFeeBps()) / 10000;
        uint256 lenderProceeds = oldLoan.repaymentAmount - successFee;
        borrowerCashback = effectivePrincipal - oldLoan.repaymentAmount;

        address oldLenderNoteHolder = promissoryNote.ownerOf(oldLoan.lenderNoteId);

        IERC20(oldLoan.loanAsset).safeTransferFrom(msg.sender, oldLenderNoteHolder, lenderProceeds);
        uint256 totalFees = successFee + refinanceFee;
        if (totalFees > 0) {
            IERC20(oldLoan.loanAsset).safeTransferFrom(
                msg.sender, registry.treasury(), totalFees
            );
        }
        if (borrowerCashback > 0) {
            IERC20(oldLoan.loanAsset).safeTransferFrom(
                msg.sender, _collateralRecipient(oldLoan), borrowerCashback
            );
        }

        oldLoan.status = LoanStatus.Refinanced;
        _burnNotes(oldLoan);
    }

    function _createRefinancedLoan(
        Loan storage oldLoan,
        RefinanceParams memory p
    ) internal returns (uint256 newLoanId) {
        newLoanId = nextLoanId++;
        uint256 newNoteId = promissoryNote.mint(p.newLender, newLoanId);

        uint256 newReceiptId;
        if (registry.obligationReceiptsEnabled()) {
            newReceiptId = obligationReceipt.mint(oldLoan.borrower, newLoanId);
        }

        uint64 maturity = uint64(block.timestamp) + p.newDuration;

        loans[newLoanId] = Loan({
            id: newLoanId,
            listingId: oldLoan.listingId,
            collateral: oldLoan.collateral,
            borrower: oldLoan.borrower,
            loanAsset: oldLoan.loanAsset,
            principal: p.newPrincipal,
            repaymentAmount: p.newRepaymentAmount,
            startTime: uint64(block.timestamp),
            maturity: maturity,
            lenderNoteId: newNoteId,
            borrowerReceiptId: newReceiptId,
            status: LoanStatus.Active
        });

        listingToActiveLoan[oldLoan.listingId] = newLoanId;

        emit PromissoryNoteMinted(newNoteId, newLoanId, p.newLender);
        if (newReceiptId != 0) {
            emit ObligationReceiptMinted(newReceiptId, newLoanId, oldLoan.borrower);
        }
        emit LoanStarted(
            newLoanId, oldLoan.listingId, oldLoan.borrower, p.newLender,
            p.newPrincipal, p.newRepaymentAmount, maturity,
            newNoteId, newReceiptId
        );
    }

    // ════════════════════════════════════════════
    //  VIEW HELPERS
    // ════════════════════════════════════════════

    function getListing(uint256 id) external view returns (Listing memory) {
        return listings[id];
    }

    function getLoan(uint256 id) external view returns (Loan memory) {
        return loans[id];
    }

    function isLoanActive(uint256 id) external view returns (bool) {
        return loans[id].status == LoanStatus.Active;
    }

    function loanPayoff(uint256 loanId) external view returns (uint256) {
        return loans[loanId].repaymentAmount;
    }

    // ════════════════════════════════════════════
    //  INTERNAL
    // ════════════════════════════════════════════

    function _requireBorrowerOrReceiptHolder(Loan storage loan) internal view {
        if (loan.borrowerReceiptId != 0) {
            address receiptHolder = obligationReceipt.ownerOf(loan.borrowerReceiptId);
            if (msg.sender != receiptHolder && msg.sender != loan.borrower) {
                revert NotBorrowerOrReceiptHolder();
            }
        } else {
            if (msg.sender != loan.borrower) revert NotBorrowerOrReceiptHolder();
        }
    }

    function _collateralRecipient(Loan storage loan) internal view returns (address) {
        if (loan.borrowerReceiptId != 0) {
            return obligationReceipt.ownerOf(loan.borrowerReceiptId);
        }
        return loan.borrower;
    }

    function _burnNotes(Loan storage loan) internal {
        promissoryNote.burn(loan.lenderNoteId);
        if (loan.borrowerReceiptId != 0) {
            obligationReceipt.burn(loan.borrowerReceiptId);
        }
    }
}
