// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {PositionFiRegistry} from "../src/PositionFiRegistry.sol";
import {PositionFiEscrow} from "../src/PositionFiEscrow.sol";
import {PositionFiOffers} from "../src/PositionFiOffers.sol";
import {PromissoryNote} from "../src/PromissoryNote.sol";
import {ObligationReceipt} from "../src/ObligationReceipt.sol";
import {MockERC20} from "../test/mocks/MockERC20.sol";
import {MockERC1155} from "../test/mocks/MockERC1155.sol";

/**
 * Deploys the full PositionFi stack to a testnet (Polygon Amoy).
 * Also deploys mock USDC and mock CTF (ERC-1155) tokens for testing.
 *
 * Usage:
 *   forge script script/DeployTestnet.s.sol:DeployTestnet \
 *     --rpc-url amoy --broadcast --verify -vvv
 *
 * Required env vars:
 *   DEPLOYER_PRIVATE_KEY - funded wallet on Amoy
 *   TREASURY_ADDRESS     - fee recipient (can be deployer)
 */
contract DeployTestnet is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("DEPLOYER_PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);
        address treasury = vm.envOr("TREASURY_ADDRESS", deployer);

        console2.log("Deployer:", deployer);
        console2.log("Treasury:", treasury);

        vm.startBroadcast(deployerKey);

        // ---------- Mock tokens ----------
        MockERC20 mockUSDC = new MockERC20("Mock USDC", "mUSDC", 6);
        console2.log("MockUSDC:", address(mockUSDC));

        MockERC1155 mockCTF = new MockERC1155();
        console2.log("MockCTF:", address(mockCTF));

        // Mint test tokens to deployer
        mockUSDC.mint(deployer, 1_000_000 * 1e6); // 1M USDC
        mockCTF.mint(deployer, 1, 100_000);
        mockCTF.mint(deployer, 2, 100_000);
        mockCTF.mint(deployer, 3, 50_000);
        console2.log("Minted test tokens to deployer");

        // ---------- Core protocol ----------
        PositionFiRegistry registry = new PositionFiRegistry(
            deployer,
            treasury,
            500,  // 5% success fee
            25    // 0.25% refinance fee
        );
        console2.log("Registry:", address(registry));

        PositionFiEscrow escrow = new PositionFiEscrow(address(registry));
        console2.log("Escrow:", address(escrow));

        PositionFiOffers offers = new PositionFiOffers(address(registry), address(escrow));
        console2.log("Offers:", address(offers));

        PromissoryNote pn = new PromissoryNote(address(escrow));
        ObligationReceipt or_ = new ObligationReceipt(address(escrow));
        console2.log("PromissoryNote:", address(pn));
        console2.log("ObligationReceipt:", address(or_));

        // ---------- Wire up ----------
        escrow.setNoteContracts(address(pn), address(or_));
        escrow.setOffersContract(address(offers));

        registry.setSupportedLoanAsset(address(mockUSDC), true);
        registry.setSupportedCollateral(address(mockCTF), true);

        vm.stopBroadcast();

        // ---------- Output for .env ----------
        console2.log("");
        console2.log("=== Copy to .env ===");
        console2.log("NEXT_PUBLIC_POSITIONFI_REGISTRY=", address(registry));
        console2.log("NEXT_PUBLIC_POSITIONFI_ESCROW=", address(escrow));
        console2.log("NEXT_PUBLIC_POSITIONFI_OFFERS=", address(offers));
        console2.log("NEXT_PUBLIC_PROMISSORY_NOTE=", address(pn));
        console2.log("NEXT_PUBLIC_OBLIGATION_RECEIPT=", address(or_));
        console2.log("NEXT_PUBLIC_MOCK_USDC=", address(mockUSDC));
        console2.log("NEXT_PUBLIC_MOCK_CTF=", address(mockCTF));
        console2.log("=== End ===");
    }
}
