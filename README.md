# Fanbase NFT Swap

AMM exchange between ERC-1155 tokens and an ERC-20 currency, based on Niftyswap (https://github.com/0xsequence/niftyswap, commit `6e0f3f6`). The exchange and factory code is identical to release 6.0.1. The upstream repository is archived.

Fanbase deploys `NiftyswapFactory20`, which creates `NiftyswapExchange20` instances.

## Changes from upstream

- `NiftyswapExchange20`: when liquidity is removed and the token share is fractional, the royalty on the rounding trade is now also taken out of the currency reserve. Before, the royalty was owed twice and the exchange could run short of currency (comment "Fanbase fix F-1").
- `Ownable`, `DelegatedOwnable`: the ownership events now report the previous owner or parent (fix F-3).
- `NiftyswapExchange20`, adding liquidity: `AddLiquidityObj` has a new field `minLiquidity`, the minimum LP tokens to receive for each id. The call reverts with `NE20#33` if fewer are minted, and 0 LP is never minted. This protects a deposit when the price moves before it executes (fix N-1). The data format of add-liquidity transfers has changed.
- `NiftyswapExchange20`, removing liquidity: a removal that would leave LP tokens with a zero currency reserve reverts with `NE20#34`. Before, anyone with a few tokens could leave a pool in that state and block trading and deposits for that id for good (fix N-2).
- `NiftyswapExchange20`, adding liquidity: only the owner of the tokens can add liquidity (`NE20#36`), not an operator the owner approved on the token contract. Before, such an operator could spend the owner's currency allowance to the exchange (fix A-2).
- `NiftyswapExchange20`, prices: `getSellPrice` multiplies and divides at full precision. Before, removing liquidity overflowed in pools with more than about 5 million currency units and locked the liquidity (fix A-1).
- `NiftyswapExchange20`, royalties: `setRoyaltyInfo` rejects a non-zero fee with a zero recipient (`NE20#35`), and no royalty is credited when an ERC-2981 token names no recipient. Before, such royalties were stuck in the exchange (fix N-3).

The 2020 audits in `audits/` cover the older ERC-1155 to ERC-1155 exchange. They do not cover `NiftyswapExchange20`.

## Build and test

```
git submodule update --init --recursive
yarn install --frozen-lockfile
forge build
forge test
```

The compiler is solc 0.8.16, as in the upstream `hardhat.config.ts`. The optimizer runs are 200 instead of 1650, so that `NiftyswapFactory20`, which contains the exchange code, stays under the 24,576-byte contract size limit after the Fanbase fixes.

## License

Apache License 2.0, see `LICENSE` and `NOTICE`.
