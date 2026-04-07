// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {IPositionFiTypes} from "./interfaces/IPositionFiTypes.sol";
import {PositionFiRegistry} from "./PositionFiRegistry.sol";
import {PositionFiEscrow} from "./PositionFiEscrow.sol";

/// @title PositionFiOffers
/// @notice Manages lender offers, USDC.e escrow, offer acceptance, and refinance initiation.
contract PositionFiOffers is IPositionFiTypes, ReentrancyGuard {
    using SafeERC20 for IERC20;

    PositionFiRegistry public immutable registry;
    PositionFiEscrow public immutable escrow;

    uint256 public nextOfferId = 1;

    mapping(uint256 => Offer) public offers;

    constructor(address _registry, address _escrow) {
        if (_registry == address(0) || _escrow == address(0)) revert ZeroAddress();
        registry = PositionFiRegistry(_registry);
        escrow = PositionFiEscrow(_escrow);
    }

    // ════════════════════════════════════════════
    //  CREATE OFFER
    // ════════════════════════════════════════════

    /// @notice Lender creates an offer on a listing. Principal is escrowed.
    /// @param listingId The listing to bid on (0 if refinance offer).
    /// @param loanId The active loan to refinance (0 if normal listing offer).
    /// @param principal Amount of USDC.e to lend.
    /// @param repaymentAmount Amount borrower must repay.
    /// @param duration Loan duration in seconds.
    /// @param expiry Unix timestamp after which the offer expires.
    function createOffer(
        uint256 listingId,
        uint256 loanId,
        uint256 principal,
        uint256 repaymentAmount,
        uint64 duration,
        uint64 expiry
    ) external nonReentrant returns (uint256 offerId) {
        if (registry.newOffersPaused()) revert ProtocolPaused();
        if (principal == 0) revert InvalidAmount();
        if (repaymentAmount < principal) revert InvalidRepayment();
        if (duration == 0) revert InvalidDuration();
        if (expiry <= block.timestamp) revert OfferExpired();

        // Validate target
        if (listingId != 0 && loanId != 0) revert InvalidAmount(); // can't be both
        if (listingId == 0 && loanId == 0) revert InvalidAmount(); // must be one

        if (listingId != 0) {
            Listing memory listing = escrow.getListing(listingId);
            if (!listing.active) revert ListingNotActive();
            if (!registry.supportedLoanAssets(listing.loanAsset)) revert UnsupportedLoanAsset();
        }

        if (loanId != 0) {
            if (!escrow.isLoanActive(loanId)) revert LoanNotActive();
        }

        offerId = nextOfferId++;

        // Determine loan asset
        address loanAsset;
        if (listingId != 0) {
            loanAsset = escrow.getListing(listingId).loanAsset;
        } else {
            loanAsset = escrow.getLoan(loanId).loanAsset;
        }

        // Escrow principal from lender
        IERC20(loanAsset).safeTransferFrom(msg.sender, address(this), principal);

        offers[offerId] = Offer({
            id: offerId,
            listingId: listingId,
            loanId: loanId,
            lender: msg.sender,
            loanAsset: loanAsset,
            principal: principal,
            repaymentAmount: repaymentAmount,
            duration: duration,
            expiry: expiry,
            active: true,
            escrowed: true
        });

        emit OfferCreated(offerId, listingId, loanId, msg.sender, principal, repaymentAmount, duration, expiry);
    }

    /// @notice Lender cancels an active offer and reclaims escrowed principal.
    function cancelOffer(uint256 offerId) external nonReentrant {
        Offer storage offer = offers[offerId];
        if (offer.lender != msg.sender) revert NotOfferLender();
        if (!offer.active) revert OfferNotActive();

        offer.active = false;

        if (offer.escrowed) {
            IERC20(offer.loanAsset).safeTransfer(msg.sender, offer.principal);
            offer.escrowed = false;
        }

        emit OfferCancelled(offerId);
    }

    // ════════════════════════════════════════════
    //  ACCEPT OFFER (normal listing)
    // ════════════════════════════════════════════

    /// @notice Borrower accepts a lender's offer. Starts the loan.
    function acceptOffer(uint256 offerId) external nonReentrant {
        Offer storage offer = offers[offerId];
        if (!offer.active) revert OfferNotActive();
        if (block.timestamp > offer.expiry) revert OfferExpired();
        if (offer.loanId != 0) revert RefinanceOfferNotForLoan(); // use acceptRefinanceOffer

        uint256 listingId = offer.listingId;
        Listing memory listing = escrow.getListing(listingId);
        if (listing.creator != msg.sender) revert NotListingCreator();
        if (!listing.active) revert ListingNotActive();

        // Validate offer terms against listing constraints
        if (offer.duration < listing.minDuration || offer.duration > listing.maxDuration) {
            revert InvalidDuration();
        }

        offer.active = false;
        offer.escrowed = false;

        // Transfer escrowed principal to borrower
        IERC20(offer.loanAsset).safeTransfer(listing.creator, offer.principal);

        // Start loan via escrow
        uint256 loanId = escrow.startLoan(
            listingId,
            offer.lender,
            offer.principal,
            offer.repaymentAmount,
            offer.duration
        );

        emit OfferAccepted(offerId, loanId);
    }

    // ════════════════════════════════════════════
    //  ACCEPT REFINANCE OFFER
    // ════════════════════════════════════════════

    /// @notice Borrower accepts a refinance offer on their active loan.
    function acceptRefinanceOffer(uint256 offerId) external nonReentrant {
        Offer storage offer = offers[offerId];
        if (!offer.active) revert OfferNotActive();
        if (block.timestamp > offer.expiry) revert OfferExpired();
        if (offer.loanId == 0) revert OfferNotForThisListing(); // not a refinance offer

        Loan memory oldLoan = escrow.getLoan(offer.loanId);
        if (oldLoan.status != LoanStatus.Active) revert LoanNotActive();
        if (msg.sender != oldLoan.borrower) revert NotBorrowerOrReceiptHolder();

        offer.active = false;
        offer.escrowed = false;

        // Approve escrow to pull funds for the refinance settlement
        IERC20(offer.loanAsset).forceApprove(address(escrow), type(uint256).max);

        // Refinance: escrow pulls funds from this contract to settle old loan and create new one
        // We need to transfer the escrowed principal to this contract first (it's already here)
        // Then let escrow pull from us
        uint256 newLoanId = escrow.refinance(
            offer.loanId,
            offer.lender,
            offer.principal,
            offer.repaymentAmount,
            offer.duration
        );

        // Reset approval
        IERC20(offer.loanAsset).forceApprove(address(escrow), 0);

        emit OfferAccepted(offerId, newLoanId);
    }

    // ════════════════════════════════════════════
    //  VIEW
    // ════════════════════════════════════════════

    function getOffer(uint256 id) external view returns (Offer memory) {
        return offers[id];
    }
}
