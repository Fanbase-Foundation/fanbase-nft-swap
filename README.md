# Fanbase NFT Swap

AMM exchange between ERC-1155 tokens and an ERC-20 currency, based on Niftyswap (https://github.com/0xsequence/niftyswap, commit `6e0f3f6`). The exchange and factory code is identical to release 6.0.1. The upstream repository is archived.

Fanbase deploys `NiftyswapFactory20`, which creates `NiftyswapExchange20` instances.

## Changes from upstream

- `NiftyswapExchange20`: when liquidity is removed and the token share is fractional, the royalty on the rounding trade is now also taken out of the currency reserve. Before, the royalty was owed twice and the exchange could run short of currency (comment "Fanbase fix F-1").
- `Ownable`, `DelegatedOwnable`: the ownership events now report the previous owner or parent (fix F-3).

The 2020 audits in `audits/` cover the older ERC-1155 to ERC-1155 exchange. They do not cover `NiftyswapExchange20`.

## Build and test

```
git submodule update --init --recursive
yarn install --frozen-lockfile
forge build
forge test
```

The compiler settings (solc 0.8.16, optimizer 1650 runs) match the upstream `hardhat.config.ts`.

## License

Apache License 2.0, see `LICENSE` and `NOTICE`.
