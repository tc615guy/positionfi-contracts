// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {PositionFiRegistry} from "../src/PositionFiRegistry.sol";
import {PositionFiEscrow} from "../src/PositionFiEscrow.sol";
import {PositionFiOffers} from "../src/PositionFiOffers.sol";
import {PromissoryNote} from "../src/PromissoryNote.sol";
import {ObligationReceipt} from "../src/ObligationReceipt.sol";

contract DeployRemaining is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("DEPLOYER_PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);

        address mockUSDC  = 0x9D0aDb74631Ad5030225a3742F3949F5ABE5b769;
        address mockCTF   = 0x3Cfec7Acb7e33cA39186f9A09E7C1baA68d16D91;
        address registry  = 0xaabDa5bB30A6CeC5D306905480680c328F9dC73b;

        console2.log("Deployer:", deployer);
        console2.log("Using existing Registry:", registry);

        vm.startBroadcast(deployerKey);

        PositionFiEscrow escrow = new PositionFiEscrow(registry);
        console2.log("Escrow:", address(escrow));

        PositionFiOffers offers = new PositionFiOffers(registry, address(escrow));
        console2.log("Offers:", address(offers));

        PromissoryNote pn = new PromissoryNote(address(escrow));
        ObligationReceipt or_ = new ObligationReceipt(address(escrow));
        console2.log("PromissoryNote:", address(pn));
        console2.log("ObligationReceipt:", address(or_));

        escrow.setNoteContracts(address(pn), address(or_));
        escrow.setOffersContract(address(offers));

        PositionFiRegistry(registry).setSupportedLoanAsset(mockUSDC, true);
        PositionFiRegistry(registry).setSupportedCollateral(mockCTF, true);

        vm.stopBroadcast();

        console2.log("");
        console2.log("=== Final addresses ===");
        console2.log("NEXT_PUBLIC_POSITIONFI_REGISTRY=", registry);
        console2.log("NEXT_PUBLIC_POSITIONFI_ESCROW=", address(escrow));
        console2.log("NEXT_PUBLIC_POSITIONFI_OFFERS=", address(offers));
        console2.log("NEXT_PUBLIC_PROMISSORY_NOTE=", address(pn));
        console2.log("NEXT_PUBLIC_OBLIGATION_RECEIPT=", address(or_));
        console2.log("NEXT_PUBLIC_MOCK_USDC=", mockUSDC);
        console2.log("NEXT_PUBLIC_MOCK_CTF=", mockCTF);
        console2.log("=== End ===");
    }
}
