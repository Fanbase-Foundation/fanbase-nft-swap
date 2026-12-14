# Fanbase NFT Swap

AMM exchange between ERC-1155 tokens and an ERC-20 currency, based on Niftyswap (https://github.com/0xsequence/niftyswap, commit `6e0f3f6`, release 6.0.1). The upstream repository is archived.

Fanbase deploys `FnbswapFactory20`, which creates `FnbswapExchange20` exchanges. Only the ERC-20 exchange is kept; the upstream ERC-1155 to ERC-1155 exchange, the wrapper and their tests are removed.

## Changes from upstream

- Names: `Niftyswap*` contracts are renamed `Fnbswap*`. Error codes (`NE20#`, `NF20#`) are kept.
- `FnbswapFactory20`: one exchange per token, currency and LP fee (no `_instance`). The LP fee must be allowed: 0.5%, 1% and 3% at deploy, the owner can allow others up to 10% (`NF20#2`, `NF20#4`).
- Platform fee: every buy and sell pays a fee set in the factory, 1% at deploy, at most 5% (`NF20#5`). It is paid on top of a buy and taken out of a sell, credited to the factory's recipient and claimed with `sendRoyalties`, like a royalty. Price getters include it.
- Removed: extra fees named by the caller of a trade (`buyTokens` and the sell data no longer take them, events no longer carry them) and the `DepositTokens` method.
- Currency transfers use OpenZeppelin `SafeERC20` 4.8.3 instead of `@uniswap/lib` `TransferHelper`; it also rejects a currency without code.
- Adding liquidity: `AddLiquidityObj` has `minCurrency`, the minimum currency to deposit for each id. With `maxCurrency` it bounds the price on both sides (`NE20#38`). 0 LP is never minted (`NE20#39`). Array lengths are checked (`NE20#33`) (fix M-1).
- When liquidity is removed and the token share is fractional, the royalty on the rounding trade is also taken out of the currency reserve. Before, the royalty was owed twice (fix F-1). That rounding trade also pays the platform fee, like any sale to the pool (fix P-1).
- `Ownable`, `DelegatedOwnable`: the ownership events report the previous owner or parent (fix F-3).
- Removing liquidity: a removal that would leave LP tokens with a zero currency reserve, or with fewer than 1000 LP tokens in all, reverts with `NE20#34` (fix N-2). The minimum keeps one LP token from being made so expensive that the next deposit loses a large part to rounding. The last provider still takes everything. But while others hold fewer than 1000 LP tokens, a provider cannot leave completely: 1000 LP tokens stay in all, and with them one whole token of each id, because tokens are not divisible. Those last LP tokens can be redeemed after one holder sends theirs to the other or somebody adds liquidity. With a platform fee and royalty of zero, the price of one LP token could be pushed up by free trades so that most of the next deposit stays behind; keep the platform fee above zero.
- Only the owner of the tokens can add liquidity (`NE20#36`), not an operator approved on the token contract (fix A-2).
- `getSellPrice` multiplies and divides at full precision, so large pools do not overflow (fix A-1).
- Royalties: `setRoyaltyInfo` rejects a non-zero fee with a zero recipient (`NE20#35`), and no royalty is credited when an ERC-2981 token names no recipient (fix N-3).

Like Uniswap V2, currencies that keep part of a transfer as a fee are not supported.

The data format of buy, sell and add-liquidity calls differs from upstream.

The 2020 audits in `audits/` cover the older ERC-1155 to ERC-1155 exchange. They do not cover `FnbswapExchange20`.

## Build and test

```
git submodule update --init --recursive
yarn install --frozen-lockfile
forge build
forge test
```

The compiler is solc 0.8.16, as in the upstream `hardhat.config.ts`. The optimizer runs are 200 instead of 1650, so that `FnbswapFactory20`, which contains the exchange code, stays under the 24,576-byte contract size limit after the Fanbase fixes.

## License

Apache License 2.0, see `LICENSE` and `NOTICE`.
