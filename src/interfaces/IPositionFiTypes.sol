// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IPositionFiTypes {
    enum LoanStatus {
        None,
        Active,
        Repaid,
        Defaulted,
        Foreclosed,
        Refinanced
    }

    struct CollateralPosition {
        address collateralContract;
        uint256 tokenId;
        uint256 amount;
    }

    struct Listing {
        uint256 id;
        address creator;
        CollateralPosition collateral;
        address loanAsset;
        uint256 desiredPrincipal;
        uint256 maxRepayment;
        uint64 minDuration;
        uint64 maxDuration;
        uint64 createdAt;
        bool active;
        bool collateralDeposited;
        bool allowPublicOffers;
    }

    struct Offer {
        uint256 id;
        uint256 listingId;
        uint256 loanId; // nonzero if refinance offer against active loan
        address lender;
        address loanAsset;
        uint256 principal;
        uint256 repaymentAmount;
        uint64 duration;
        uint64 expiry;
        bool active;
        bool escrowed;
    }

    struct Loan {
        uint256 id;
        uint256 listingId;
        CollateralPosition collateral;
        address borrower;
        address loanAsset;
        uint256 principal;
        uint256 repaymentAmount;
        uint64 startTime;
        uint64 maturity;
        uint256 lenderNoteId;
        uint256 borrowerReceiptId;
        LoanStatus status;
    }

    // ──────── Events ────────

    event ListingCreated(
        uint256 indexed listingId,
        address indexed creator,
        address collateralContract,
        uint256 tokenId,
        uint256 amount,
        address loanAsset,
        uint256 desiredPrincipal,
        uint256 maxRepayment,
        uint64 minDuration,
        uint64 maxDuration
    );

    event ListingCancelled(uint256 indexed listingId);

    event OfferCreated(
        uint256 indexed offerId,
        uint256 indexed listingId,
        uint256 indexed loanId,
        address lender,
        uint256 principal,
        uint256 repaymentAmount,
        uint64 duration,
        uint64 expiry
    );

    event OfferCancelled(uint256 indexed offerId);

    event OfferAccepted(uint256 indexed offerId, uint256 indexed loanId);

    event LoanStarted(
        uint256 indexed loanId,
        uint256 indexed listingId,
        address borrower,
        address lender,
        uint256 principal,
        uint256 repaymentAmount,
        uint64 maturity,
        uint256 lenderNoteId,
        uint256 borrowerReceiptId
    );

    event LoanRepaid(uint256 indexed loanId, address repayer, uint256 amount);

    event LoanForeclosed(uint256 indexed loanId, address forecloser);

    event LoanRefinanced(
        uint256 indexed oldLoanId,
        uint256 indexed newLoanId,
        uint256 indexed newOfferId,
        address newLender,
        uint256 newPrincipal,
        uint256 borrowerCashback
    );

    event PromissoryNoteMinted(uint256 indexed noteId, uint256 indexed loanId, address indexed lender);

    event ObligationReceiptMinted(uint256 indexed receiptId, uint256 indexed loanId, address indexed borrower);

    // ──────── Errors ────────

    error NotListingCreator();
    error ListingNotActive();
    error ListingAlreadyHasLoan();
    error CollateralAlreadyDeposited();
    error CollateralNotDeposited();
    error UnsupportedCollateral();
    error UnsupportedLoanAsset();
    error InvalidDuration();
    error InvalidAmount();
    error InvalidRepayment();
    error OfferNotActive();
    error OfferExpired();
    error OfferNotForThisListing();
    error NotOfferLender();
    error LoanNotActive();
    error LoanNotMatured();
    error LoanAlreadyMatured();
    error NotLenderNoteHolder();
    error NotBorrowerOrReceiptHolder();
    error RepaymentAfterForeclosure();
    error ProtocolPaused();
    error ZeroAddress();
    error TransferFailed();
    error InsufficientRefinancePrincipal();
    error RefinanceOfferNotForLoan();
}
