// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title OracleMock
/// @notice A Morpho Blue oracle with a fixed price, for the replay lab's clone markets (a MOCK). Twelve instances give
/// the twelve clone markets distinct ids (a market id hashes the oracle address). The price is immutable: nobody can
/// move it, so no clone position can ever be liquidated by an oracle change.
/// @dev Morpho scales prices by 1e36; 1e36 is parity, which is the right price for wstETH/WETH and weETH/WETH
/// clones whose only purpose is to carry the exogenous borrower's (over-collateralized) debt.
contract OracleMock {
    /// @notice Collateral price in loan-token units, scaled by 1e36.
    uint256 public immutable price;

    constructor(uint256 price_) {
        price = price_;
    }
}
