# Fanbase NFT Swap

Fanbase NFT Swap is an automated market maker for ERC-1155 tokens. Each exchange trades the tokens of one ERC-1155 collection for one ERC-20 currency, with a separate liquidity pool for every token id. It is based on [Niftyswap](https://github.com/0xsequence/niftyswap).

## Contracts

- [`FnbswapFactory20`](src/contracts/exchange/FnbswapFactory20.sol) creates exchanges, one per collection, currency and LP fee, and holds the platform fee.
- [`FnbswapExchange20`](src/contracts/exchange/FnbswapExchange20.sol) holds the pools of a collection, trades and issues LP tokens, which are ERC-1155 too.

## Fees

- **LP fee**: 0.5%, 1% or 3%, chosen when the exchange is created. It stays in the pool.
- **Platform fee**: 1% at deployment, at most 5%.
- **Royalty**: paid to the creator of the collection, by ERC-2981 where the collection supports it.

The price getters with royalty include the platform fee.

## Differences from Niftyswap

Based on release 6.0.1 (`6e0f3f6`). Only the exchange with an ERC-20 currency is kept.

- One exchange per collection, currency and LP fee; LP fees come from a list set by the owner.
- A platform fee is added; extra fees named by the caller of a trade are removed.
- Liquidity can be added with a minimum as well as a maximum amount of currency.
- Only the owner of the tokens can add them as liquidity.
- Rounding, overflow and royalty accounting are corrected, and transfers use OpenZeppelin `SafeERC20`.

The call data of trades and deposits differs from Niftyswap.

## Good to know

- Currencies that take a fee on transfer are not supported.
- After a withdrawal a pool holds either nothing or at least 1000 LP tokens. A provider may therefore have to leave a small remainder while others hold fewer than that.
- The reports in [`audits`](audits) are the 2020 audits of Niftyswap. They do not cover `FnbswapExchange20`.

## Deployments

Ethereum (1), Arbitrum One (42161), Optimism (10), Polygon (137) and Avalanche (43114) have the same addresses:

| Contract | Address | Explorers |
|---|---|---|
| FnbswapFactory20 | `0x9cB0465166D5C7D492113D1b0317b53397Bd4553` | [Ethereum](https://etherscan.io/address/0x9cB0465166D5C7D492113D1b0317b53397Bd4553) · [Arbitrum One](https://arbiscan.io/address/0x9cB0465166D5C7D492113D1b0317b53397Bd4553) · [Optimism](https://optimistic.etherscan.io/address/0x9cB0465166D5C7D492113D1b0317b53397Bd4553) · [Polygon](https://polygonscan.com/address/0x9cB0465166D5C7D492113D1b0317b53397Bd4553) · [Avalanche](https://snowscan.xyz/address/0x9cB0465166D5C7D492113D1b0317b53397Bd4553) |

BNB Chain (56) has its own addresses. Do not use the ones above there:

| Contract | Address |
|---|---|
| FnbswapFactory20 | [`0x8eeA55a77DE2c5242c634a74173784a811580BdE`](https://bscscan.com/address/0x8eeA55a77DE2c5242c634a74173784a811580BdE) |

### Testnet

Arbitrum Sepolia (421614), for testing only:

| Contract | Address |
|---|---|
| FnbswapFactory20 | [`0x972628a5284A0d74Fb486a5f703DEfF030aE7b96`](https://sepolia.arbiscan.io/address/0x972628a5284A0d74Fb486a5f703DEfF030aE7b96) |

## Build and test

Requires [Foundry](https://book.getfoundry.sh) and Yarn.

```
git submodule update --init --recursive
yarn install --frozen-lockfile
forge build
forge test
```

## License

Apache-2.0, see [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE).
