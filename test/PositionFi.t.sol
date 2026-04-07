// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test, console2} from "forge-std/Test.sol";

import {PositionFiRegistry} from "../src/PositionFiRegistry.sol";
import {PositionFiEscrow} from "../src/PositionFiEscrow.sol";
import {PositionFiOffers} from "../src/PositionFiOffers.sol";
import {PromissoryNote} from "../src/PromissoryNote.sol";
import {ObligationReceipt} from "../src/ObligationReceipt.sol";
import {IPositionFiTypes} from "../src/interfaces/IPositionFiTypes.sol";

import {MockERC1155} from "./mocks/MockERC1155.sol";
import {MockERC20} from "./mocks/MockERC20.sol";

contract PositionFiTestBase is Test, IPositionFiTypes {
    PositionFiRegistry registry;
    PositionFiEscrow escrow;
    PositionFiOffers offerContract;
    PromissoryNote promissoryNote;
    ObligationReceipt obligationReceipt;

    MockERC1155 ctf; // mock Polymarket CTF
    MockERC20 usdc;

    address deployer = address(0xD00D);
    address treasury = address(0xFEE);
    address borrower = address(0xB0B);
    address lender1 = address(0xA1);
    address lender2 = address(0xA2);
    address attacker = address(0xBAD);

    uint256 constant TOKEN_ID = 42;
    uint256 constant COLLATERAL_AMOUNT = 1000e6; // 1000 shares (6 decimals used for clarity)
    uint256 constant PRINCIPAL = 500e6;
    uint256 constant REPAYMENT = 525e6; // 5% interest
    uint64 constant DURATION = 7 days;

    function setUp() public virtual {
        vm.startPrank(deployer);

        // Deploy mocks
        ctf = new MockERC1155();
        usdc = new MockERC20("USD Coin", "USDC", 6);

        // Deploy protocol
        registry = new PositionFiRegistry(deployer, treasury, 500, 25); // 5% success fee, 0.25% refi fee
        escrow = new PositionFiEscrow(address(registry));
        offerContract = new PositionFiOffers(address(registry), address(escrow));

        // Deploy notes (need escrow address)
        promissoryNote = new PromissoryNote(address(escrow));
        obligationReceipt = new ObligationReceipt(address(escrow));

        // Wire up
        escrow.setNoteContracts(address(promissoryNote), address(obligationReceipt));
        escrow.setOffersContract(address(offerContract));

        // Configure registry
        registry.setSupportedCollateral(address(ctf), true);
        registry.setSupportedLoanAsset(address(usdc), true);

        vm.stopPrank();

        // Mint tokens
        ctf.mint(borrower, TOKEN_ID, COLLATERAL_AMOUNT);
        usdc.mint(lender1, 10_000e6);
        usdc.mint(lender2, 10_000e6);
        usdc.mint(borrower, 1_000e6);

        // Approvals
        vm.prank(borrower);
        ctf.setApprovalForAll(address(escrow), true);

        vm.prank(lender1);
        usdc.approve(address(offerContract), type(uint256).max);

        vm.prank(lender2);
        usdc.approve(address(offerContract), type(uint256).max);

        vm.prank(borrower);
        usdc.approve(address(escrow), type(uint256).max);
    }

    function _createDefaultListing() internal returns (uint256 listingId) {
        vm.prank(borrower);
        listingId = escrow.createListing(
            address(ctf),
            TOKEN_ID,
            COLLATERAL_AMOUNT,
            address(usdc),
            PRINCIPAL,
            REPAYMENT,
            1 hours,
            30 days,
            true
        );
    }

    function _createDefaultOffer(uint256 listingId) internal returns (uint256 offerId) {
        vm.prank(lender1);
        offerId = offerContract.createOffer(
            listingId,
            0, // not refinance
            PRINCIPAL,
            REPAYMENT,
            DURATION,
            uint64(block.timestamp + 1 days)
        );
    }

    function _createDefaultLoan() internal returns (uint256 listingId, uint256 offerId, uint256 loanId) {
        listingId = _createDefaultListing();
        offerId = _createDefaultOffer(listingId);

        vm.prank(borrower);
        offerContract.acceptOffer(offerId);

        // Loan id is 1 (first loan)
        loanId = 1;
    }
}

// ═══════════════════════════════════════
//  LISTING TESTS
// ═══════════════════════════════════════

contract ListingTest is PositionFiTestBase {
    function test_createListing() public {
        uint256 listingId = _createDefaultListing();

        Listing memory listing = escrow.getListing(listingId);
        assertEq(listing.id, 1);
        assertEq(listing.creator, borrower);
        assertEq(listing.collateral.collateralContract, address(ctf));
        assertEq(listing.collateral.tokenId, TOKEN_ID);
        assertEq(listing.collateral.amount, COLLATERAL_AMOUNT);
        assertEq(listing.loanAsset, address(usdc));
        assertEq(listing.desiredPrincipal, PRINCIPAL);
        assertEq(listing.maxRepayment, REPAYMENT);
        assertTrue(listing.active);
        assertTrue(listing.collateralDeposited);
        assertTrue(listing.allowPublicOffers);

        // Collateral should be in escrow
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), COLLATERAL_AMOUNT);
        assertEq(ctf.balanceOf(borrower, TOKEN_ID), 0);
    }

    function test_cancelListing() public {
        uint256 listingId = _createDefaultListing();

        vm.prank(borrower);
        escrow.cancelListing(listingId);

        Listing memory listing = escrow.getListing(listingId);
        assertFalse(listing.active);

        // Collateral returned
        assertEq(ctf.balanceOf(borrower, TOKEN_ID), COLLATERAL_AMOUNT);
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), 0);
    }

    function test_revert_cancelListing_notCreator() public {
        uint256 listingId = _createDefaultListing();

        vm.prank(attacker);
        vm.expectRevert(NotListingCreator.selector);
        escrow.cancelListing(listingId);
    }

    function test_revert_cancelListing_inactive() public {
        uint256 listingId = _createDefaultListing();

        vm.prank(borrower);
        escrow.cancelListing(listingId);

        vm.prank(borrower);
        vm.expectRevert(ListingNotActive.selector);
        escrow.cancelListing(listingId);
    }

    function test_revert_createListing_unsupportedCollateral() public {
        vm.prank(borrower);
        vm.expectRevert(UnsupportedCollateral.selector);
        escrow.createListing(
            address(0x1234), TOKEN_ID, COLLATERAL_AMOUNT,
            address(usdc), PRINCIPAL, REPAYMENT, 1 hours, 30 days, true
        );
    }

    function test_revert_createListing_unsupportedLoanAsset() public {
        vm.prank(borrower);
        vm.expectRevert(UnsupportedLoanAsset.selector);
        escrow.createListing(
            address(ctf), TOKEN_ID, COLLATERAL_AMOUNT,
            address(0x5678), PRINCIPAL, REPAYMENT, 1 hours, 30 days, true
        );
    }

    function test_revert_createListing_paused() public {
        vm.prank(deployer);
        registry.setPause(true, false);

        vm.prank(borrower);
        vm.expectRevert(ProtocolPaused.selector);
        escrow.createListing(
            address(ctf), TOKEN_ID, COLLATERAL_AMOUNT,
            address(usdc), PRINCIPAL, REPAYMENT, 1 hours, 30 days, true
        );
    }

    function test_revert_createListing_zeroAmount() public {
        vm.prank(borrower);
        vm.expectRevert(InvalidAmount.selector);
        escrow.createListing(
            address(ctf), TOKEN_ID, 0,
            address(usdc), PRINCIPAL, REPAYMENT, 1 hours, 30 days, true
        );
    }

    function test_revert_createListing_invalidRepayment() public {
        vm.prank(borrower);
        vm.expectRevert(InvalidRepayment.selector);
        escrow.createListing(
            address(ctf), TOKEN_ID, COLLATERAL_AMOUNT,
            address(usdc), PRINCIPAL, PRINCIPAL - 1, 1 hours, 30 days, true
        );
    }

    function test_revert_createListing_invalidDuration() public {
        vm.prank(borrower);
        vm.expectRevert(InvalidDuration.selector);
        escrow.createListing(
            address(ctf), TOKEN_ID, COLLATERAL_AMOUNT,
            address(usdc), PRINCIPAL, REPAYMENT, 1 hours, 0, true
        );
    }
}

// ═══════════════════════════════════════
//  OFFER TESTS
// ═══════════════════════════════════════

contract OfferTest is PositionFiTestBase {
    function test_createOffer() public {
        uint256 listingId = _createDefaultListing();
        uint256 offerId = _createDefaultOffer(listingId);

        Offer memory offer = offerContract.getOffer(offerId);
        assertEq(offer.id, 1);
        assertEq(offer.listingId, listingId);
        assertEq(offer.lender, lender1);
        assertEq(offer.principal, PRINCIPAL);
        assertEq(offer.repaymentAmount, REPAYMENT);
        assertEq(offer.duration, DURATION);
        assertTrue(offer.active);
        assertTrue(offer.escrowed);

        // Principal should be escrowed in offer contract
        assertEq(usdc.balanceOf(address(offerContract)), PRINCIPAL);
    }

    function test_cancelOffer() public {
        uint256 listingId = _createDefaultListing();
        uint256 offerId = _createDefaultOffer(listingId);

        uint256 balBefore = usdc.balanceOf(lender1);

        vm.prank(lender1);
        offerContract.cancelOffer(offerId);

        Offer memory offer = offerContract.getOffer(offerId);
        assertFalse(offer.active);
        assertFalse(offer.escrowed);

        // Principal returned
        assertEq(usdc.balanceOf(lender1), balBefore + PRINCIPAL);
    }

    function test_revert_cancelOffer_notLender() public {
        uint256 listingId = _createDefaultListing();
        uint256 offerId = _createDefaultOffer(listingId);

        vm.prank(attacker);
        vm.expectRevert(NotOfferLender.selector);
        offerContract.cancelOffer(offerId);
    }

    function test_revert_createOffer_paused() public {
        uint256 listingId = _createDefaultListing();

        vm.prank(deployer);
        registry.setPause(false, true);

        vm.prank(lender1);
        vm.expectRevert(ProtocolPaused.selector);
        offerContract.createOffer(listingId, 0, PRINCIPAL, REPAYMENT, DURATION, uint64(block.timestamp + 1 days));
    }

    function test_revert_createOffer_expired() public {
        uint256 listingId = _createDefaultListing();

        vm.prank(lender1);
        vm.expectRevert(OfferExpired.selector);
        offerContract.createOffer(listingId, 0, PRINCIPAL, REPAYMENT, DURATION, uint64(block.timestamp));
    }
}

// ═══════════════════════════════════════
//  LOAN LIFECYCLE TESTS
// ═══════════════════════════════════════

contract LoanLifecycleTest is PositionFiTestBase {
    function test_acceptOffer_startsLoan() public {
        (uint256 listingId, , uint256 loanId) = _createDefaultLoan();

        Loan memory loan = escrow.getLoan(loanId);
        assertEq(loan.id, 1);
        assertEq(loan.listingId, listingId);
        assertEq(loan.borrower, borrower);
        assertEq(loan.principal, PRINCIPAL);
        assertEq(loan.repaymentAmount, REPAYMENT);
        assertTrue(loan.status == LoanStatus.Active);

        // Borrower received principal
        assertEq(usdc.balanceOf(borrower), 1_000e6 + PRINCIPAL);

        // Notes minted
        assertEq(promissoryNote.ownerOf(loan.lenderNoteId), lender1);
        assertEq(obligationReceipt.ownerOf(loan.borrowerReceiptId), borrower);

        // Collateral still in escrow
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), COLLATERAL_AMOUNT);
    }

    function test_repayLoan() public {
        (, , uint256 loanId) = _createDefaultLoan();

        uint256 lenderBalBefore = usdc.balanceOf(lender1);
        uint256 treasuryBalBefore = usdc.balanceOf(treasury);

        vm.prank(borrower);
        escrow.repayLoan(loanId);

        Loan memory loan = escrow.getLoan(loanId);
        assertTrue(loan.status == LoanStatus.Repaid);

        // Interest = 25e6, fee = 5% of 25e6 = 1.25e6
        uint256 interest = REPAYMENT - PRINCIPAL;
        uint256 protocolFee = (interest * 500) / 10000;
        uint256 lenderProceeds = REPAYMENT - protocolFee;

        assertEq(usdc.balanceOf(lender1), lenderBalBefore + lenderProceeds);
        assertEq(usdc.balanceOf(treasury), treasuryBalBefore + protocolFee);

        // Collateral returned to borrower
        assertEq(ctf.balanceOf(borrower, TOKEN_ID), COLLATERAL_AMOUNT);
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), 0);
    }

    function test_revert_repayLoan_notBorrower() public {
        (, , uint256 loanId) = _createDefaultLoan();

        vm.prank(attacker);
        vm.expectRevert(NotBorrowerOrReceiptHolder.selector);
        escrow.repayLoan(loanId);
    }

    function test_revert_repayLoan_alreadyRepaid() public {
        (, , uint256 loanId) = _createDefaultLoan();

        vm.prank(borrower);
        escrow.repayLoan(loanId);

        vm.prank(borrower);
        vm.expectRevert(LoanNotActive.selector);
        escrow.repayLoan(loanId);
    }
}

// ═══════════════════════════════════════
//  FORECLOSURE TESTS
// ═══════════════════════════════════════

contract ForeclosureTest is PositionFiTestBase {
    function test_foreclose_afterMaturity() public {
        (, , uint256 loanId) = _createDefaultLoan();

        Loan memory loan = escrow.getLoan(loanId);

        // Warp past maturity
        vm.warp(loan.maturity + 1);

        vm.prank(lender1);
        escrow.foreclose(loanId);

        Loan memory foreclosed = escrow.getLoan(loanId);
        assertTrue(foreclosed.status == LoanStatus.Foreclosed);

        // Lender received collateral
        assertEq(ctf.balanceOf(lender1, TOKEN_ID), COLLATERAL_AMOUNT);
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), 0);
    }

    function test_revert_foreclose_beforeMaturity() public {
        (, , uint256 loanId) = _createDefaultLoan();

        vm.prank(lender1);
        vm.expectRevert(LoanNotMatured.selector);
        escrow.foreclose(loanId);
    }

    function test_revert_foreclose_notNoteHolder() public {
        (, , uint256 loanId) = _createDefaultLoan();

        Loan memory loan = escrow.getLoan(loanId);
        vm.warp(loan.maturity + 1);

        vm.prank(attacker);
        vm.expectRevert(NotLenderNoteHolder.selector);
        escrow.foreclose(loanId);
    }

    function test_revert_repay_afterForeclosure() public {
        (, , uint256 loanId) = _createDefaultLoan();

        Loan memory loan = escrow.getLoan(loanId);
        vm.warp(loan.maturity + 1);

        vm.prank(lender1);
        escrow.foreclose(loanId);

        vm.prank(borrower);
        vm.expectRevert(LoanNotActive.selector);
        escrow.repayLoan(loanId);
    }
}

// ═══════════════════════════════════════
//  NOTE TRANSFER TESTS
// ═══════════════════════════════════════

contract NoteTransferTest is PositionFiTestBase {
    function test_promissoryNote_transfer_changesRepaymentRecipient() public {
        (, , uint256 loanId) = _createDefaultLoan();

        Loan memory loan = escrow.getLoan(loanId);
        uint256 noteId = loan.lenderNoteId;

        // Transfer note from lender1 to lender2
        vm.prank(lender1);
        promissoryNote.transferFrom(lender1, lender2, noteId);

        assertEq(promissoryNote.ownerOf(noteId), lender2);

        // Repay: lender2 should receive funds
        uint256 lender2BalBefore = usdc.balanceOf(lender2);

        vm.prank(borrower);
        escrow.repayLoan(loanId);

        uint256 interest = REPAYMENT - PRINCIPAL;
        uint256 protocolFee = (interest * 500) / 10000;
        uint256 lenderProceeds = REPAYMENT - protocolFee;

        assertEq(usdc.balanceOf(lender2), lender2BalBefore + lenderProceeds);
    }

    function test_promissoryNote_transfer_changesForeclosureRights() public {
        (, , uint256 loanId) = _createDefaultLoan();

        Loan memory loan = escrow.getLoan(loanId);
        uint256 noteId = loan.lenderNoteId;

        // Transfer note
        vm.prank(lender1);
        promissoryNote.transferFrom(lender1, lender2, noteId);

        vm.warp(loan.maturity + 1);

        // Original lender can't foreclose
        vm.prank(lender1);
        vm.expectRevert(NotLenderNoteHolder.selector);
        escrow.foreclose(loanId);

        // New note holder can foreclose
        vm.prank(lender2);
        escrow.foreclose(loanId);

        assertEq(ctf.balanceOf(lender2, TOKEN_ID), COLLATERAL_AMOUNT);
    }
}

// ═══════════════════════════════════════
//  REFINANCE TESTS
// ═══════════════════════════════════════

contract RefinanceTest is PositionFiTestBase {
    function test_refinance_samePrincipal() public {
        (, , uint256 loanId) = _createDefaultLoan();

        // New principal must cover old repayment + refinance fee.
        // refinanceFee = newPrincipal * 25 / 10000
        // effectivePrincipal = newPrincipal - refinanceFee >= REPAYMENT
        // newPrincipal >= REPAYMENT * 10000 / (10000 - 25)
        // We use a slightly larger amount to be safe.
        uint256 newPrincipal = (REPAYMENT * 10000 + 9974) / 9975; // ceiling division
        uint256 newRepayment = newPrincipal + 10e6;

        vm.prank(lender2);
        uint256 refiOfferId = offerContract.createOffer(
            0, loanId, newPrincipal, newRepayment, 14 days,
            uint64(block.timestamp + 1 days)
        );

        uint256 lender1BalBefore = usdc.balanceOf(lender1);

        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(refiOfferId);

        // Old loan refinanced
        Loan memory oldLoan = escrow.getLoan(loanId);
        assertTrue(oldLoan.status == LoanStatus.Refinanced);

        // New loan created (id=2)
        uint256 newLoanId = 2;
        Loan memory newLoan = escrow.getLoan(newLoanId);
        assertTrue(newLoan.status == LoanStatus.Active);
        assertEq(newLoan.principal, newPrincipal);
        assertEq(newLoan.borrower, borrower);

        // Lender1 got paid (old repayment - success fee on old interest)
        uint256 interest = REPAYMENT - PRINCIPAL;
        uint256 successFee = (interest * 500) / 10000;
        uint256 lenderProceeds = REPAYMENT - successFee;
        assertEq(usdc.balanceOf(lender1), lender1BalBefore + lenderProceeds);

        // New lender holds the new note
        assertEq(promissoryNote.ownerOf(newLoan.lenderNoteId), lender2);

        // Collateral still in escrow
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), COLLATERAL_AMOUNT);
    }

    function test_refinance_largerPrincipal_borrowerCashback() public {
        (, , uint256 loanId) = _createDefaultLoan();

        uint256 newPrincipal = REPAYMENT + 200e6; // large enough to cover fee + cashback
        uint256 newRepayment = newPrincipal + 30e6;

        vm.prank(lender2);
        uint256 refiOfferId = offerContract.createOffer(
            0, loanId, newPrincipal, newRepayment, 14 days,
            uint64(block.timestamp + 1 days)
        );

        uint256 borrowerBalBefore = usdc.balanceOf(borrower);

        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(refiOfferId);

        // cashback = effectivePrincipal - oldRepayment
        // effectivePrincipal = newPrincipal - refinanceFee
        uint256 refinanceFee = (newPrincipal * 25) / 10000;
        uint256 expectedCashback = newPrincipal - refinanceFee - REPAYMENT;
        assertEq(usdc.balanceOf(borrower), borrowerBalBefore + expectedCashback);
    }

    function test_revert_refinance_insufficientPrincipal() public {
        (, , uint256 loanId) = _createDefaultLoan();

        // Principal exactly equals REPAYMENT but refinance fee makes it insufficient
        vm.prank(lender2);
        uint256 refiOfferId = offerContract.createOffer(
            0, loanId,
            REPAYMENT, // not enough after refinance fee
            REPAYMENT + 5e6,
            14 days,
            uint64(block.timestamp + 1 days)
        );

        vm.prank(borrower);
        vm.expectRevert(InsufficientRefinancePrincipal.selector);
        offerContract.acceptRefinanceOffer(refiOfferId);
    }

    function test_refinance_atomicPayoff() public {
        (, , uint256 loanId) = _createDefaultLoan();

        // Use principal large enough to cover repayment + refinance fee
        uint256 newPrincipal = (REPAYMENT * 10000 + 9974) / 9975;

        vm.prank(lender2);
        uint256 refiOfferId = offerContract.createOffer(
            0, loanId, newPrincipal, newPrincipal + 5e6, 7 days,
            uint64(block.timestamp + 1 days)
        );

        uint256 lender1Before = usdc.balanceOf(lender1);
        uint256 escrowCtfBefore = ctf.balanceOf(address(escrow), TOKEN_ID);

        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(refiOfferId);

        // Collateral stayed in escrow (never left)
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), escrowCtfBefore);

        // Old lender was paid
        assertTrue(usdc.balanceOf(lender1) > lender1Before);

        // New loan is active
        assertTrue(escrow.isLoanActive(2));

        // Old loan is refinanced
        assertFalse(escrow.isLoanActive(loanId));
    }
}

// ═══════════════════════════════════════
//  OFFER EXPIRY + LIFECYCLE EDGE CASES
// ═══════════════════════════════════════

contract OfferLifecycleTest is PositionFiTestBase {
    function test_revert_acceptExpiredOffer() public {
        uint256 listingId = _createDefaultListing();

        vm.prank(lender1);
        uint256 offerId = offerContract.createOffer(
            listingId, 0, PRINCIPAL, REPAYMENT, DURATION,
            uint64(block.timestamp + 1 hours)
        );

        // Warp past expiry
        vm.warp(block.timestamp + 2 hours);

        vm.prank(borrower);
        vm.expectRevert(OfferExpired.selector);
        offerContract.acceptOffer(offerId);
    }

    function test_revert_acceptCancelledOffer() public {
        uint256 listingId = _createDefaultListing();
        uint256 offerId = _createDefaultOffer(listingId);

        vm.prank(lender1);
        offerContract.cancelOffer(offerId);

        vm.prank(borrower);
        vm.expectRevert(OfferNotActive.selector);
        offerContract.acceptOffer(offerId);
    }

    function test_multipleOffers_onlyOneAccepted() public {
        uint256 listingId = _createDefaultListing();
        uint256 offer1 = _createDefaultOffer(listingId);

        vm.prank(lender2);
        uint256 offer2 = offerContract.createOffer(
            listingId, 0, PRINCIPAL + 10e6, REPAYMENT + 15e6, DURATION,
            uint64(block.timestamp + 1 days)
        );

        // Accept offer1
        vm.prank(borrower);
        offerContract.acceptOffer(offer1);

        // Offer2 still active, but listing is consumed
        Offer memory o2 = offerContract.getOffer(offer2);
        assertTrue(o2.active); // offer stays active but listing is gone

        // Lender2 can still cancel and reclaim
        vm.prank(lender2);
        offerContract.cancelOffer(offer2);
    }
}

// ═══════════════════════════════════════
//  PAUSED STATE TESTS
// ═══════════════════════════════════════

contract PausedStateTest is PositionFiTestBase {
    function test_repay_worksWhenPaused() public {
        (, , uint256 loanId) = _createDefaultLoan();

        vm.prank(deployer);
        registry.setPause(true, true);

        // Repayment should still work even when paused
        vm.prank(borrower);
        escrow.repayLoan(loanId);

        Loan memory loan = escrow.getLoan(loanId);
        assertTrue(loan.status == LoanStatus.Repaid);
    }

    function test_foreclose_worksWhenPaused() public {
        (, , uint256 loanId) = _createDefaultLoan();

        vm.prank(deployer);
        registry.setPause(true, true);

        Loan memory loan = escrow.getLoan(loanId);
        vm.warp(loan.maturity + 1);

        vm.prank(lender1);
        escrow.foreclose(loanId);

        Loan memory foreclosed = escrow.getLoan(loanId);
        assertTrue(foreclosed.status == LoanStatus.Foreclosed);
    }
}

// ═══════════════════════════════════════
//  REGISTRY TESTS
// ═══════════════════════════════════════

contract RegistryTest is PositionFiTestBase {
    function test_setFees() public {
        vm.prank(deployer);
        registry.setFees(1000, 50);
        assertEq(registry.successFeeBps(), 1000);
        assertEq(registry.refinanceFeeBps(), 50);
    }

    function test_revert_setFees_tooHigh() public {
        vm.prank(deployer);
        vm.expectRevert(PositionFiRegistry.FeeTooHigh.selector);
        registry.setFees(2001, 0);
    }

    function test_revert_setTreasury_zeroAddress() public {
        vm.prank(deployer);
        vm.expectRevert(PositionFiRegistry.ZeroAddress.selector);
        registry.setTreasury(address(0));
    }

    function test_onlyOwner() public {
        vm.prank(attacker);
        vm.expectRevert();
        registry.setFees(100, 100);
    }
}

// ═══════════════════════════════════════
//  FUZZ TESTS
// ═══════════════════════════════════════

contract FuzzTest is PositionFiTestBase {
    function testFuzz_repaymentFees(uint256 principal, uint256 interestBps) public {
        principal = bound(principal, 1e6, 1_000_000e6);
        interestBps = bound(interestBps, 1, 5000); // 0.01% to 50%

        uint256 interest = (principal * interestBps) / 10000;
        uint256 repayment = principal + interest;

        // Mint enough
        ctf.mint(borrower, TOKEN_ID + 1, COLLATERAL_AMOUNT);
        usdc.mint(lender1, repayment);
        usdc.mint(borrower, repayment);

        vm.prank(borrower);
        ctf.setApprovalForAll(address(escrow), true);

        vm.prank(borrower);
        uint256 listingId = escrow.createListing(
            address(ctf), TOKEN_ID + 1, COLLATERAL_AMOUNT,
            address(usdc), principal, repayment,
            1 hours, 30 days, true
        );

        vm.prank(lender1);
        uint256 offerId = offerContract.createOffer(
            listingId, 0, principal, repayment, DURATION,
            uint64(block.timestamp + 1 days)
        );

        vm.prank(borrower);
        offerContract.acceptOffer(offerId);

        uint256 loanId = escrow.nextLoanId() - 1;

        uint256 protocolFee = (interest * 500) / 10000;
        uint256 lenderProceeds = repayment - protocolFee;

        uint256 lenderBefore = usdc.balanceOf(lender1);
        uint256 treasuryBefore = usdc.balanceOf(treasury);

        vm.prank(borrower);
        escrow.repayLoan(loanId);

        assertEq(usdc.balanceOf(lender1), lenderBefore + lenderProceeds);
        assertEq(usdc.balanceOf(treasury), treasuryBefore + protocolFee);
    }

    function testFuzz_cannotForecloseBeforeMaturity(uint64 warpOffset) public {
        (, , uint256 loanId) = _createDefaultLoan();
        Loan memory loan = escrow.getLoan(loanId);

        // warp to some time before maturity
        warpOffset = uint64(bound(warpOffset, 0, DURATION - 1));
        vm.warp(loan.startTime + warpOffset);

        vm.prank(lender1);
        vm.expectRevert(LoanNotMatured.selector);
        escrow.foreclose(loanId);
    }
}
