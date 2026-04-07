// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";

/// @title ObligationReceipt
/// @notice ERC-721 representing borrower rights for a PositionFi loan.
///         Whoever holds this token may repay and reclaim collateral.
contract ObligationReceipt is ERC721 {
    address public immutable escrow;
    uint256 private _nextId = 1;

    mapping(uint256 => uint256) public receiptToLoan; // receiptId => loanId

    error OnlyEscrow();

    modifier onlyEscrow() {
        if (msg.sender != escrow) revert OnlyEscrow();
        _;
    }

    constructor(address _escrow) ERC721("PositionFi Obligation Receipt", "pfOR") {
        escrow = _escrow;
    }

    function mint(address to, uint256 loanId) external onlyEscrow returns (uint256 receiptId) {
        receiptId = _nextId++;
        receiptToLoan[receiptId] = loanId;
        _mint(to, receiptId);
    }

    function burn(uint256 receiptId) external onlyEscrow {
        _burn(receiptId);
        delete receiptToLoan[receiptId];
    }
}
