// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {PositionFiRegistry} from "../src/PositionFiRegistry.sol";
import {PositionFiEscrow} from "../src/PositionFiEscrow.sol";
import {PositionFiOffers} from "../src/PositionFiOffers.sol";
import {PromissoryNote} from "../src/PromissoryNote.sol";
import {ObligationReceipt} from "../src/ObligationReceipt.sol";
import {IPositionFiTypes} from "../src/interfaces/IPositionFiTypes.sol";
import {MockERC1155} from "./mocks/MockERC1155.sol";
import {MockERC20} from "./mocks/MockERC20.sol";

contract RefinanceEdgeCaseTest is Test, IPositionFiTypes {
    PositionFiRegistry registry;
    PositionFiEscrow escrow;
    PositionFiOffers offerContract;
    PromissoryNote promissoryNote;
    ObligationReceipt obligationReceipt;

    MockERC1155 ctf;
    MockERC20 usdc;

    address deployer = address(0xD00D);
    address treasury = address(0xFEE);
    address borrower = address(0xB0B);
    address lender1 = address(0xA1);
    address lender2 = address(0xA2);
    address lender3 = address(0xA3);

    uint256 constant TOKEN_ID = 42;
    uint256 constant AMOUNT = 1000e6;
    uint256 constant PRINCIPAL = 500e6;
    uint256 constant REPAYMENT = 525e6;
    uint64 constant DURATION = 7 days;

    function setUp() public {
        vm.startPrank(deployer);
        ctf = new MockERC1155();
        usdc = new MockERC20("USDC", "USDC", 6);
        registry = new PositionFiRegistry(deployer, treasury, 500, 25);
        escrow = new PositionFiEscrow(address(registry));
        offerContract = new PositionFiOffers(address(registry), address(escrow));
        promissoryNote = new PromissoryNote(address(escrow));
        obligationReceipt = new ObligationReceipt(address(escrow));
        escrow.setNoteContracts(address(promissoryNote), address(obligationReceipt));
        escrow.setOffersContract(address(offerContract));
        registry.setSupportedCollateral(address(ctf), true);
        registry.setSupportedLoanAsset(address(usdc), true);
        vm.stopPrank();

        ctf.mint(borrower, TOKEN_ID, AMOUNT);
        for (uint160 i = 1; i <= 3; i++) {
            address lender = address(uint160(0xA0) + i);
            usdc.mint(lender, 100_000e6);
            vm.prank(lender);
            usdc.approve(address(offerContract), type(uint256).max);
        }
        usdc.mint(borrower, 10_000e6);

        vm.prank(borrower);
        ctf.setApprovalForAll(address(escrow), true);
        vm.prank(borrower);
        usdc.approve(address(escrow), type(uint256).max);
    }

    function _createLoan() internal returns (uint256 loanId) {
        vm.prank(borrower);
        uint256 listingId = escrow.createListing(
            address(ctf), TOKEN_ID, AMOUNT, address(usdc),
            PRINCIPAL, REPAYMENT, 1 hours, 30 days, true
        );

        vm.prank(lender1);
        uint256 offerId = offerContract.createOffer(
            listingId, 0, PRINCIPAL, REPAYMENT, DURATION,
            uint64(block.timestamp + 1 days)
        );

        vm.prank(borrower);
        offerContract.acceptOffer(offerId);
        loanId = 1;
    }

    function _refiPrincipal(uint256 oldRepayment) internal pure returns (uint256) {
        // newPrincipal * (10000 - 25) / 10000 >= oldRepayment
        // newPrincipal >= oldRepayment * 10000 / 9975
        return (oldRepayment * 10000 + 9974) / 9975;
    }

    // ═══════ Sequential refinances ═══════

    function test_doubleRefinance() public {
        uint256 loan1 = _createLoan();

        // First refinance: lender2 refinances loan1
        uint256 refi1Principal = _refiPrincipal(REPAYMENT);
        uint256 refi1Repayment = refi1Principal + 20e6;

        vm.prank(lender2);
        uint256 refiOffer1 = offerContract.createOffer(
            0, loan1, refi1Principal, refi1Repayment, 14 days,
            uint64(block.timestamp + 1 days)
        );

        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(refiOffer1);

        uint256 loan2 = 2;
        assertTrue(escrow.isLoanActive(loan2));
        assertFalse(escrow.isLoanActive(loan1));

        // Second refinance: lender3 refinances loan2
        uint256 refi2Principal = _refiPrincipal(refi1Repayment);
        uint256 refi2Repayment = refi2Principal + 15e6;

        vm.prank(lender3);
        uint256 refiOffer2 = offerContract.createOffer(
            0, loan2, refi2Principal, refi2Repayment, 21 days,
            uint64(block.timestamp + 1 days)
        );

        uint256 lender2Before = usdc.balanceOf(lender2);

        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(refiOffer2);

        uint256 loan3 = 3;
        assertTrue(escrow.isLoanActive(loan3));
        assertFalse(escrow.isLoanActive(loan2));

        // Lender2 was paid off
        assertTrue(usdc.balanceOf(lender2) > lender2Before);

        // Collateral is still in escrow, untouched through two refinances
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), AMOUNT);

        // Original borrower can still repay
        vm.prank(borrower);
        escrow.repayLoan(loan3);

        // Collateral returned to borrower
        assertEq(ctf.balanceOf(borrower, TOKEN_ID), AMOUNT);
    }

    // ═══════ Same lender refinance ═══════

    function test_sameLenderRefinance() public {
        uint256 loan1 = _createLoan();

        uint256 refiPrincipal = _refiPrincipal(REPAYMENT);

        // Lender1 refinances their own loan (extending duration, changing terms)
        vm.prank(lender1);
        uint256 refiOfferId = offerContract.createOffer(
            0, loan1, refiPrincipal, refiPrincipal + 5e6, 30 days,
            uint64(block.timestamp + 1 days)
        );

        uint256 lender1Before = usdc.balanceOf(lender1);

        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(refiOfferId);

        uint256 loan2 = 2;
        assertTrue(escrow.isLoanActive(loan2));

        // Lender1 is both the old and new lender - they effectively pay themselves
        // minus fees, and get a new promissory note
        Loan memory newLoan = escrow.getLoan(loan2);
        assertEq(promissoryNote.ownerOf(newLoan.lenderNoteId), lender1);
    }

    // ═══════ Refinance near maturity ═══════

    function test_refinanceNearMaturity() public {
        uint256 loan1 = _createLoan();

        Loan memory loan = escrow.getLoan(loan1);

        // Warp to 1 second before maturity
        vm.warp(loan.maturity - 1);

        uint256 refiPrincipal = _refiPrincipal(REPAYMENT);

        vm.prank(lender2);
        uint256 refiOfferId = offerContract.createOffer(
            0, loan1, refiPrincipal, refiPrincipal + 10e6, 14 days,
            uint64(block.timestamp + 1 days)
        );

        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(refiOfferId);

        uint256 loan2 = 2;
        assertTrue(escrow.isLoanActive(loan2));

        // New loan has fresh maturity
        Loan memory newLoan = escrow.getLoan(loan2);
        assertTrue(newLoan.maturity > block.timestamp);
    }

    // ═══════ Cannot refinance after foreclosure ═══════

    function test_revert_refinanceAfterForeclosure() public {
        uint256 loan1 = _createLoan();

        uint256 refiPrincipal = _refiPrincipal(REPAYMENT);

        // Create offer while loan is still active
        vm.prank(lender2);
        uint256 refiOfferId = offerContract.createOffer(
            0, loan1, refiPrincipal, refiPrincipal + 10e6, 14 days,
            uint64(block.timestamp + 30 days) // long expiry
        );

        // Foreclose the loan
        Loan memory loan = escrow.getLoan(loan1);
        vm.warp(loan.maturity + 1);
        vm.prank(lender1);
        escrow.foreclose(loan1);

        // Attempt to accept the stale refinance offer
        vm.prank(borrower);
        vm.expectRevert(LoanNotActive.selector);
        offerContract.acceptRefinanceOffer(refiOfferId);
    }

    // ═══════ Cannot refinance after repayment ═══════

    function test_revert_refinanceAfterRepayment() public {
        uint256 loan1 = _createLoan();

        uint256 refiPrincipal = _refiPrincipal(REPAYMENT);

        // Create offer while loan is still active
        vm.prank(lender2);
        uint256 refiOfferId = offerContract.createOffer(
            0, loan1, refiPrincipal, refiPrincipal + 10e6, 14 days,
            uint64(block.timestamp + 30 days)
        );

        // Repay the loan
        vm.prank(borrower);
        escrow.repayLoan(loan1);

        // Attempt to accept the stale refinance offer
        vm.prank(borrower);
        vm.expectRevert(LoanNotActive.selector);
        offerContract.acceptRefinanceOffer(refiOfferId);
    }

    // ═══════ Note transfer then refinance ═══════

    function test_refinanceAfterNoteTransfer() public {
        uint256 loan1 = _createLoan();

        Loan memory loan = escrow.getLoan(loan1);

        // Transfer promissory note to lender3
        vm.prank(lender1);
        promissoryNote.transferFrom(lender1, lender3, loan.lenderNoteId);

        // Refinance should pay the new note holder (lender3), not lender1
        uint256 refiPrincipal = _refiPrincipal(REPAYMENT);

        vm.prank(lender2);
        uint256 refiOfferId = offerContract.createOffer(
            0, loan1, refiPrincipal, refiPrincipal + 10e6, 14 days,
            uint64(block.timestamp + 1 days)
        );

        uint256 lender3Before = usdc.balanceOf(lender3);
        uint256 lender1Before = usdc.balanceOf(lender1);

        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(refiOfferId);

        // Lender3 (note holder) received proceeds, not lender1
        assertTrue(usdc.balanceOf(lender3) > lender3Before);
        assertEq(usdc.balanceOf(lender1), lender1Before); // lender1 got nothing
    }

    // ═══════ Refinance with zero-fee config ═══════

    function test_refinanceWithZeroFees() public {
        vm.prank(deployer);
        registry.setFees(0, 0);

        uint256 loan1 = _createLoan();

        // With no fees, newPrincipal just needs to equal oldRepayment
        vm.prank(lender2);
        uint256 refiOfferId = offerContract.createOffer(
            0, loan1, REPAYMENT, REPAYMENT + 10e6, 14 days,
            uint64(block.timestamp + 1 days)
        );

        uint256 lender1Before = usdc.balanceOf(lender1);
        uint256 treasuryBefore = usdc.balanceOf(treasury);

        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(refiOfferId);

        // With 0% fees: lender1 gets full repayment, treasury gets nothing
        assertEq(usdc.balanceOf(lender1), lender1Before + REPAYMENT);
        assertEq(usdc.balanceOf(treasury), treasuryBefore);

        // Borrower gets zero cashback (exact match)
        uint256 loan2 = 2;
        assertTrue(escrow.isLoanActive(loan2));
    }

    // ═══════ Collateral invariant: never lost or duplicated ═══════

    function test_invariant_collateralNeverLost() public {
        uint256 loan1 = _createLoan();

        // Collateral in escrow
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), AMOUNT);
        assertEq(ctf.balanceOf(borrower, TOKEN_ID), 0);
        assertEq(ctf.balanceOf(lender1, TOKEN_ID), 0);

        // Refinance
        uint256 refiPrincipal = _refiPrincipal(REPAYMENT);
        vm.prank(lender2);
        uint256 refiOfferId = offerContract.createOffer(
            0, loan1, refiPrincipal, refiPrincipal + 10e6, 14 days,
            uint64(block.timestamp + 1 days)
        );
        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(refiOfferId);

        // Still in escrow after refinance
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), AMOUNT);

        // Repay new loan
        uint256 loan2 = 2;
        vm.prank(borrower);
        escrow.repayLoan(loan2);

        // Collateral returned to borrower, not duplicated
        assertEq(ctf.balanceOf(borrower, TOKEN_ID), AMOUNT);
        assertEq(ctf.balanceOf(address(escrow), TOKEN_ID), 0);
        assertEq(ctf.balanceOf(lender1, TOKEN_ID), 0);
        assertEq(ctf.balanceOf(lender2, TOKEN_ID), 0);
    }

    // ═══════ Fuzz: refinance settlement math ═══════

    struct FuzzVars {
        uint256 interest;
        uint256 repayment;
        uint256 freshTokenId;
        uint256 listingId;
        uint256 offerId;
        uint256 loanId;
        uint256 minRefiPrincipal;
        uint256 newPrincipal;
        uint256 refiOfferId;
        uint256 lender1Before;
        uint256 treasuryBefore;
        uint256 borrowerBefore;
    }

    function testFuzz_refinanceSettlement(
        uint256 principal,
        uint256 interestBps,
        uint256 cashbackExtra
    ) public {
        principal = bound(principal, 10e6, 10_000e6);
        interestBps = bound(interestBps, 10, 5000);
        cashbackExtra = bound(cashbackExtra, 0, 1000e6);

        FuzzVars memory v;
        v.interest = (principal * interestBps) / 10000;
        v.repayment = principal + v.interest;

        v.freshTokenId = TOKEN_ID + 100;
        ctf.mint(borrower, v.freshTokenId, AMOUNT);
        vm.prank(borrower);
        ctf.setApprovalForAll(address(escrow), true);

        usdc.mint(lender1, v.repayment + cashbackExtra + 1000e6);
        usdc.mint(lender2, v.repayment + cashbackExtra + 1000e6);
        usdc.mint(borrower, v.repayment + cashbackExtra + 1000e6);

        vm.prank(borrower);
        v.listingId = escrow.createListing(
            address(ctf), v.freshTokenId, AMOUNT, address(usdc),
            principal, v.repayment, 1 hours, 90 days, true
        );

        vm.prank(lender1);
        v.offerId = offerContract.createOffer(
            v.listingId, 0, principal, v.repayment, DURATION,
            uint64(block.timestamp + 1 days)
        );
        vm.prank(borrower);
        offerContract.acceptOffer(v.offerId);
        v.loanId = escrow.nextLoanId() - 1;

        uint256 feeBps = registry.refinanceFeeBps();
        v.minRefiPrincipal = (v.repayment * 10000 + (10000 - feeBps - 1)) / (10000 - feeBps);
        v.newPrincipal = v.minRefiPrincipal + cashbackExtra;

        v.lender1Before = usdc.balanceOf(lender1);
        v.treasuryBefore = usdc.balanceOf(treasury);
        v.borrowerBefore = usdc.balanceOf(borrower);

        vm.prank(lender2);
        v.refiOfferId = offerContract.createOffer(
            0, v.loanId, v.newPrincipal, v.newPrincipal + v.interest, 14 days,
            uint64(block.timestamp + 1 days)
        );
        vm.prank(borrower);
        offerContract.acceptRefinanceOffer(v.refiOfferId);

        _verifySettlement(v, principal, feeBps);
    }

    function _verifySettlement(FuzzVars memory v, uint256, uint256 feeBps) internal view {
        uint256 refinanceFee = (v.newPrincipal * feeBps) / 10000;
        uint256 successFee = (v.interest * registry.successFeeBps()) / 10000;
        uint256 lenderProceeds = v.repayment - successFee;
        uint256 expectedCashback = v.newPrincipal - refinanceFee - v.repayment;

        assertEq(usdc.balanceOf(lender1), v.lender1Before + lenderProceeds, "lender proceeds");
        assertEq(usdc.balanceOf(treasury), v.treasuryBefore + successFee + refinanceFee, "treasury fees");
        assertEq(usdc.balanceOf(borrower), v.borrowerBefore + expectedCashback, "borrower cashback");

        uint256 totalDistributed = lenderProceeds + successFee + refinanceFee + expectedCashback;
        assertEq(totalDistributed, v.newPrincipal, "settlement invariant");
    }
}
