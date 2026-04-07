// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {PositionFiRegistry} from "../src/PositionFiRegistry.sol";
import {PositionFiEscrow} from "../src/PositionFiEscrow.sol";
import {PositionFiOffers} from "../src/PositionFiOffers.sol";
import {PromissoryNote} from "../src/PromissoryNote.sol";
import {ObligationReceipt} from "../src/ObligationReceipt.sol";

contract DeployPositionFi is Script {
    // Polygon mainnet addresses
    address constant USDC_E = 0x2791Bca1f2de4661ED88A30C99A7a9449Aa84174;
    address constant POLYMARKET_CTF = 0x4D97DCd97eC945f40cF65F87097ACe5EA0476045;

    function run() external {
        uint256 deployerKey = vm.envUint("DEPLOYER_PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);
        address treasury = vm.envAddress("TREASURY_ADDRESS");

        vm.startBroadcast(deployerKey);

        // 1. Registry
        PositionFiRegistry registry = new PositionFiRegistry(
            deployer,
            treasury,
            500,  // 5% success fee
            25    // 0.25% refinance fee
        );
        console2.log("Registry:", address(registry));

        // 2. Escrow
        PositionFiEscrow escrow = new PositionFiEscrow(address(registry));
        console2.log("Escrow:", address(escrow));

        // 3. Offers
        PositionFiOffers offers = new PositionFiOffers(address(registry), address(escrow));
        console2.log("Offers:", address(offers));

        // 4. Note contracts
        PromissoryNote pn = new PromissoryNote(address(escrow));
        ObligationReceipt or_ = new ObligationReceipt(address(escrow));
        console2.log("PromissoryNote:", address(pn));
        console2.log("ObligationReceipt:", address(or_));

        // 5. Wire up
        escrow.setNoteContracts(address(pn), address(or_));
        escrow.setOffersContract(address(offers));

        // 6. Configure supported assets
        registry.setSupportedLoanAsset(USDC_E, true);
        registry.setSupportedCollateral(POLYMARKET_CTF, true);

        vm.stopBroadcast();

        console2.log("Deployment complete");
    }
}
