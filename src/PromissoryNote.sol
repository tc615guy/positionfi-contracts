// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";

/// @title PromissoryNote
/// @notice ERC-721 representing lender rights for a PositionFi loan.
///         Whoever holds this token receives repayment proceeds or may foreclose.
contract PromissoryNote is ERC721 {
    address public immutable escrow;
    uint256 private _nextId = 1;

    mapping(uint256 => uint256) public noteToLoan; // noteId => loanId

    error OnlyEscrow();

    modifier onlyEscrow() {
        if (msg.sender != escrow) revert OnlyEscrow();
        _;
    }

    constructor(address _escrow) ERC721("PositionFi Promissory Note", "pfPN") {
        escrow = _escrow;
    }

    /// @notice Mints a new promissory note to the lender. Called by escrow on loan start.
    /// @return noteId The minted token id.
    function mint(address to, uint256 loanId) external onlyEscrow returns (uint256 noteId) {
        noteId = _nextId++;
        noteToLoan[noteId] = loanId;
        _mint(to, noteId);
    }

    /// @notice Burns a note. Called by escrow on repayment, foreclosure, or refinance.
    function burn(uint256 noteId) external onlyEscrow {
        _burn(noteId);
        delete noteToLoan[noteId];
    }
}
