// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title PositionFiRegistry
/// @notice Protocol configuration: supported assets, fees, pause flags, treasury.
contract PositionFiRegistry is Ownable {
    // ──── Supported assets ────
    mapping(address => bool) public supportedLoanAssets;
    mapping(address => bool) public supportedCollateralContracts;

    // ──── Fees (basis points) ────
    uint256 public successFeeBps; // fee on interest earned by lender
    uint256 public refinanceFeeBps; // fee on new principal at refinance
    uint256 public constant MAX_FEE_BPS = 2000; // 20% hard cap

    // ──── Treasury ────
    address public treasury;

    // ──── Pause flags ────
    bool public newListingsPaused;
    bool public newOffersPaused;

    // ──── Obligation receipt toggle ────
    bool public obligationReceiptsEnabled;

    // ──── Events ────
    event LoanAssetUpdated(address indexed asset, bool supported);
    event CollateralContractUpdated(address indexed asset, bool supported);
    event FeesUpdated(uint256 successFeeBps, uint256 refinanceFeeBps);
    event TreasuryUpdated(address indexed treasury);
    event PauseUpdated(bool newListingsPaused, bool newOffersPaused);
    event ObligationReceiptsToggled(bool enabled);

    // ──── Errors ────
    error FeeTooHigh();
    error ZeroAddress();

    constructor(
        address _owner,
        address _treasury,
        uint256 _successFeeBps,
        uint256 _refinanceFeeBps
    ) Ownable(_owner) {
        if (_treasury == address(0)) revert ZeroAddress();
        if (_successFeeBps > MAX_FEE_BPS || _refinanceFeeBps > MAX_FEE_BPS) revert FeeTooHigh();
        treasury = _treasury;
        successFeeBps = _successFeeBps;
        refinanceFeeBps = _refinanceFeeBps;
        obligationReceiptsEnabled = true;
    }

    function setSupportedLoanAsset(address asset, bool supported) external onlyOwner {
        if (asset == address(0)) revert ZeroAddress();
        supportedLoanAssets[asset] = supported;
        emit LoanAssetUpdated(asset, supported);
    }

    function setSupportedCollateral(address collateral, bool supported) external onlyOwner {
        if (collateral == address(0)) revert ZeroAddress();
        supportedCollateralContracts[collateral] = supported;
        emit CollateralContractUpdated(collateral, supported);
    }

    function setFees(uint256 _successFeeBps, uint256 _refinanceFeeBps) external onlyOwner {
        if (_successFeeBps > MAX_FEE_BPS || _refinanceFeeBps > MAX_FEE_BPS) revert FeeTooHigh();
        successFeeBps = _successFeeBps;
        refinanceFeeBps = _refinanceFeeBps;
        emit FeesUpdated(_successFeeBps, _refinanceFeeBps);
    }

    function setTreasury(address _treasury) external onlyOwner {
        if (_treasury == address(0)) revert ZeroAddress();
        treasury = _treasury;
        emit TreasuryUpdated(_treasury);
    }

    function setPause(bool _newListings, bool _newOffers) external onlyOwner {
        newListingsPaused = _newListings;
        newOffersPaused = _newOffers;
        emit PauseUpdated(_newListings, _newOffers);
    }

    function setObligationReceipts(bool enabled) external onlyOwner {
        obligationReceiptsEnabled = enabled;
        emit ObligationReceiptsToggled(enabled);
    }
}
