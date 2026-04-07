# PositionFi Smart Contracts

P2P lending protocol for Polymarket prediction market positions on Polygon.

Borrow USDC against your Polymarket positions. Keep the upside. No liquidations. Atomic refinancing.

## Deployed Contracts (Polygon Mainnet)

All contracts are **verified on Polygonscan** — click to read the source code.

| Contract | Address | Polygonscan |
|----------|---------|-------------|
| **PositionFiRegistry** | `0x893E9E6ABa4FF3B535d31eD05908c5f25d78D281` | [View](https://polygonscan.com/address/0x893e9e6aba4ff3b535d31ed05908c5f25d78d281#code) |
| **PositionFiEscrow** | `0xEfB7d27dDc3BdD4bD93EaDd603151eFAc3654Fb0` | [View](https://polygonscan.com/address/0xefb7d27ddc3bdd4bd93eadd603151efac3654fb0#code) |
| **PositionFiOffers** | `0xfc964b9F929DAA95b91E470B8Ce7EE37cc7de859` | [View](https://polygonscan.com/address/0xfc964b9f929daa95b91e470b8ce7ee37cc7de859#code) |
| **PromissoryNote** | `0x4a957EA5449480Db183F3330031552868011bDE0` | [View](https://polygonscan.com/address/0x4a957ea5449480db183f3330031552868011bde0#code) |
| **ObligationReceipt** | `0x66a9D4332b8B60D9C8cF7b0521b087c6992326F0` | [View](https://polygonscan.com/address/0x66a9d4332b8b60d9c8cf7b0521b087c6992326f0#code) |

## Architecture

```
PositionFiRegistry ── config: fees, supported assets, pause
       │
PositionFiEscrow ──── core: listings, loans, repay, foreclose, refinance
       │
PositionFiOffers ──── offers: create, accept, cancel, refinance offers
       │
PromissoryNote ────── ERC-721: lender's claim on loan repayment/collateral
ObligationReceipt ─── ERC-721: borrower's receipt to reclaim collateral
```

**Flow:**
1. Borrower lists a Polymarket ERC-1155 position as collateral → tokens held in Escrow
2. Lenders submit offers (principal, repayment, duration) → USDC escrowed
3. Borrower accepts best offer → loan starts, NFTs minted to both parties
4. Borrower repays before maturity → collateral returned, lender gets repayment
5. If borrower defaults → lender forecloses after maturity, claims collateral
6. Refinance → atomically settle old loan + start new one in a single tx

## Key Features

- **No oracles, no liquidations** — maturity-based settlement only
- **Atomic refinancing** — roll into better terms in one transaction
- **ERC-721 loan receipts** — tradeable Promissory Notes and Obligation Receipts
- **Configurable fees** — success fee on interest + refinance fee on new principal
- **Multi-asset support** — registry pattern for adding new collateral/loan tokens

## Development

```bash
# Install Foundry dependencies
forge install

# Build
forge build

# Test
forge test -vvv

# Deploy (requires .env with DEPLOYER_PRIVATE_KEY)
forge script script/Deploy.s.sol --rpc-url polygon --broadcast
```

## License

MIT
