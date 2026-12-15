// Deploys the NFT exchange on Arbitrum Sepolia and checks every function with real transactions.
//   node testnet/nft-swap.cjs deploy   node testnet/nft-swap.cjs check
const { fs, path, T, ethers, provider, A, B, C, art, rows, start, rd, eth, code, now, row, eq, tx, no, errors, deploy, stripped } = require("./lib.cjs");
const S = path.resolve(__dirname, ".."), OUT = process.env.OUT || path.join(S, "deployments");
const build = (f, c = f) => art(path.join(S, `foundry_artifacts/${f}.sol/${c}.json`));
const aF = build("FnbswapFactory20"), aX = build("FnbswapExchange20"), aM = build("ERC1155MetadataPrefix"), aN = build("ERC1155Mock"), aR = build("ERC1155RoyaltyMock");
const aH = build("FanbaseAudit14.test", "HookCurrency"), aE = build("FanbaseAudit14.test", "Reenterer"), aQ = art(path.join(T, "artifacts/contracts/mocks/MockUsdtNoReturn.sol/MockUsdtNoReturn.json"));
const HASH = "0x039f7d2be2bce98b3487f802bf1c4de4a8cf3eb280497f191482a856b6bd3a72"; // the reviewed build, as in DeployFanbase.s.sol
const USDC = "0x0ff861d14ee7D8bC6551a847A34FD6DBad5AdA21";
const erc20 = ["function mint(address,uint256)", "function approve(address,uint256)", "function transfer(address,uint256)", "function balanceOf(address) view returns(uint256)"];
const MAX = ethers.MaxUint256, Z = ethers.ZeroAddress, ARTIST = "0x00000000000000000000000000000000000A4715", FEE = 100n;
const abi = ethers.AbiCoder.defaultAbiCoder(), u = (x) => ethers.parseUnits(x, 6), dl = () => Math.floor(Date.now() / 1000) + 3600;
const sellData = (min = 0n, to = Z, t = dl()) => abi.encode(["bytes4", "tuple(address,uint256,uint256)"], ["0xade79c7a", [to, min, t]]);
const addData = (max, min = max.map(() => 0n), t = dl()) => abi.encode(["bytes4", "tuple(uint256[],uint256,uint256[])"], ["0x82da2b73", [max, t, min]]);
const remData = (cur, tok, t = dl()) => abi.encode(["bytes4", "tuple(uint256[],uint256[],uint256)"], ["0x5c0bf259", [cur, tok, t]]);

// the rules written again from SPEC, independent of the contract
const up = (a, b) => (a + b - 1n) / b;
const buyBase = (k, c, t, lp) => up(c * k * 1000n, (t - k) * (1000n - lp));
const sellBase = (k, c, t, lp) => (k * (1000n - lp) * c) / (t * 1000n + k * (1000n - lp));
const part = (x, f) => (x * f) / 10000n;
function removal(pool, c, t, total, lp, roy, fee) {
  let cur = pool * c; const tok = pool * t, rest = tok % total; let fees = 0n;
  if (rest) {
    const vt = (t - tok / total) * total, vc = (c - cur / total) * total;
    if (vt && vc) { const g = sellBase(rest, vc, vt, lp), a = part(g, roy), b = part(g, fee); cur += g - a - b; fees = a / total + b / total; }
  }
  return { cur: cur / total, tok: tok / total, fees };
}

async function doDeploy() {
  const file = path.join(OUT, "421614.json");
  if (fs.existsSync(file)) throw Error("already deployed: " + file);
  if (ethers.keccak256(aF.bytecode.object) !== HASH) throw Error("not the reviewed build");
  const before = await provider.getBalance(A.address), f = await deploy(A, aF, [A.address, C, FEE]);
  const d = { chainId: 421614, factory: f.contractAddress, owner: A.address, platformFeeRecipient: C, platformFee: Number(FEE), deployer: A.address, deployBlock: f.blockNumber, factoryTx: f.hash, spentEth: ethers.formatEther(before - (await eth(A.address))), deployedAt: new Date().toISOString() };
  fs.mkdirSync(OUT, { recursive: true }); fs.writeFileSync(file, JSON.stringify(d, null, 2) + "\n"); console.log(d);
}

async function check() {
  const d = art(path.join(OUT, "421614.json")); await start();
  const eth0 = (await eth(A.address)) + (await eth(B.address));
  const F = new ethers.Contract(d.factory, aF.abi, provider), usdc = new ethers.Contract(USDC, erc20, provider);
  const at = (a, x) => new ethers.Contract(a, x.abi, provider), bal = (t, a) => rd(t, "balanceOf(address)", a), nb = (t, a, id) => rd(t, "balanceOf(address,uint256)", a, id);
  const make = async (a, args) => at((await deploy(A, a, args)).contractAddress, a);
  const GAS = { gasLimit: 8000000n };

  // ---- factory
  row("code", "factory on chain = our build", (await stripped(d.factory, aF)).same);
  eq("Factory.getOwner", "the deployer", await rd(F, "getOwner"), A.address); eq("Factory.platformFeeInfo", "treasury, 1%", await rd(F, "platformFeeInfo"), [C, FEE]);
  eq("Factory.MAX_LP_FEE/MAX_PLATFORM_FEE", "10% and 5%", [await rd(F, "MAX_LP_FEE"), await rd(F, "MAX_PLATFORM_FEE")], [100n, 500n]);
  eq("Factory.lpFeeAllowed", "0.5%, 1%, 3% yes; 0, 2%, 10% no", [await rd(F, "lpFeeAllowed", 5), await rd(F, "lpFeeAllowed", 10), await rd(F, "lpFeeAllowed", 30), await rd(F, "lpFeeAllowed", 0), await rd(F, "lpFeeAllowed", 20), await rd(F, "lpFeeAllowed", 100)], [true, true, true, false, false, false]);
  const own = "Ownable#onlyOwner: SENDER_IS_NOT_OWNER";
  await no("Factory.setLpFeeAllowed", "stranger", B, F, "setLpFeeAllowed", [20, true], own); await no("Factory.setLpFeeAllowed", "above 10%", A, F, "setLpFeeAllowed", [101, true], "NF20#4");
  await no("Factory.setPlatformFee", "stranger", B, F, "setPlatformFee", [B.address, 1], own); await no("Factory.setPlatformFee", "above 5%", A, F, "setPlatformFee", [C, 501], "NF20#5"); await no("Factory.setPlatformFee", "a fee without a recipient", A, F, "setPlatformFee", [Z, 1], "NF20#6");
  await no("Factory.transferOwnership", "stranger", B, F, "transferOwnership", [B.address], own); await no("Factory.transferOwnership", "zero address", A, F, "transferOwnership", [Z], "Ownable#transferOwnership: INVALID_ADDRESS"); await no("Factory.setMetadataContract", "stranger", B, F, "setMetadataContract", [B.address], own);
  let r = await tx(A, F, "transferOwnership", [B.address]), ev = F.interface.parseLog(r.logs[0]); eq("Factory.transferOwnership", "handed over, event names both owners", [await rd(F, "getOwner"), ev.args[0], ev.args[1]], [B.address, A.address, B.address], r.hash);
  await no("Factory.setPlatformFee", "the old owner after the handover", A, F, "setPlatformFee", [A.address, 1], own); r = await tx(B, F, "transferOwnership", [A.address]); eq("Factory.transferOwnership", "returned", await rd(F, "getOwner"), A.address, r.hash);

  const nft = await make(aN), roy = await make(aR), t0 = nft.target;
  r = await tx(B, F, "createExchange", [t0, USDC, 10]); const x = await rd(F, "tokensToExchange", t0, USDC, 10), X = at(x, aX); ev = r.logs.map((l) => F.interface.parseLog(l)).find((l) => l?.name === "NewExchange");
  eq("Factory.createExchange", "anyone creates, event is right", ev.args, [t0, USDC, 10n, x], r.hash);
  const cx = await stripped(x, aX); row("code", "exchange on chain = our build; inside only our addresses and the fee", cx.same && [...cx.values].every((v) => [BigInt(t0), BigInt(USDC), BigInt(d.factory), 990n, 0n].includes(v)), [...cx.values].length + " values");
  await no("Factory.createExchange", "the same exchange twice", B, F, "createExchange", [t0, USDC, 10], "NF20#1", GAS); await no("Factory.createExchange", "a fee that is not allowed", B, F, "createExchange", [t0, USDC, 20], "NF20#2", GAS); await no("Factory.createExchange", "zero collection", B, F, "createExchange", [Z, USDC, 10], "NE20#1", GAS); await no("Factory.createExchange", "zero currency", B, F, "createExchange", [t0, Z, 10], "NE20#1", GAS);
  r = await tx(A, F, "setLpFeeAllowed", [20, true]); eq("Factory.setLpFeeAllowed", "2% allowed", await rd(F, "lpFeeAllowed", 20), true, r.hash); r = await tx(B, F, "createExchange", [t0, USDC, 20]); const x2 = await rd(F, "tokensToExchange", t0, USDC, 20);
  eq("Factory.getPairExchanges", "both exchanges", await rd(F, "getPairExchanges", t0, USDC), [x, x2], r.hash); eq("Factory.tokensToExchange", "different exchanges for 1% and 2%", x !== x2 && x2 !== Z, true);
  r = await tx(A, F, "setLpFeeAllowed", [20, false]); eq("Factory.setLpFeeAllowed", "forbidden again, the old exchange keeps 2%", [await rd(F, "lpFeeAllowed", 20), await rd(at(x2, aX), "getLPFee")], [false, 20n], r.hash);

  // ---- getters and pictures of LP tokens
  eq("Exchange.getTokenAddress/getCurrencyInfo/getFactoryAddress", "set", [await rd(X, "getTokenAddress"), await rd(X, "getCurrencyInfo"), await rd(X, "getFactoryAddress")], [t0, USDC, d.factory]); eq("Exchange.getLPFee", "1%", await rd(X, "getLPFee"), 10n); eq("Exchange.getOwner", "the factory owner", await rd(X, "getOwner"), A.address);
  eq("Exchange.getGlobalRoyaltyFee/getGlobalRoyaltyRecipient", "none at start", [await rd(X, "getGlobalRoyaltyFee"), await rd(X, "getGlobalRoyaltyRecipient")], [0n, Z]);
  eq("Exchange.supportsInterface", "ERC-165, ERC-1155, receiver, metadata yes; random no", await Promise.all(["0x01ffc9a7", "0xd9b67a26", "0x4e2312e0", "0x0e89341c", "0xffffffff"].map((i) => rd(X, "supportsInterface", i))), [true, true, true, true, false]);
  await no("Exchange.uri", "no picture contract set yet", A, X, "uri", [1], "reverted without a reason");
  const M = await make(aM, ["https://example.com/", true, A.address]); r = await tx(A, F, "setMetadataContract", [M.target]); eq("Factory.setMetadataContract", "set", await rd(F, "metadataProvider"), M.target, r.hash); eq("Factory.metadataProvider", "set", await rd(F, "metadataProvider"), M.target);
  eq("Exchange.uri", "link with the id and the exchange address", await rd(X, "uri", 12), `https://example.com/12@${x.toLowerCase()}`); await no("Metadata.setUriPrefix", "stranger", B, M, "setUriPrefix", ["x"], own); r = await tx(A, M, "setUriPrefix", ["https://example.org/"]); eq("Metadata.setUriPrefix", "changed for every exchange", await rd(X, "uri", 7), `https://example.org/7@${x.toLowerCase()}`, r.hash); 

  // ---- liquidity in
  for (const w of [A, B]) { await tx(w, usdc, "mint", [w.address, u("1000000")]); await tx(w, usdc, "approve", [x, MAX]); await tx(w, nft, "batchMintMock", [w.address, [1, 2, 3, 4, 5], [1000, 1000, 100000, 1000, 1000], "0x"]); }
  const state = async (ex, coll, id) => [(await rd(ex, "getCurrencyReserves", [id]))[0], await nb(coll, ex.target, id), (await rd(ex, "getTotalSupply", [id]))[0]];
  const send = (w, id, k, data, coll = nft, to = x) => [w.address, to, id, k, data], one = "safeTransferFrom", many = "safeBatchTransferFrom";
  const bad = (fn, what, w, args, why, f = one, coll = nft) => no(fn, what, w, coll, f, args, why);
  const add = "Exchange.addLiquidity", sell = "Exchange.sellTokens", rem = "Exchange.removeLiquidity", buy = "Exchange.buyTokens";
  await bad(add, "late transaction", A, send(A, 1, 100, addData([u("1000")], [0n], 1)), "NE20#10"); await bad(add, "zero currency", A, send(A, 1, 100, addData([0n])), "NE20#11"); await bad(add, "zero tokens", A, send(A, 1, 0, addData([u("1")])), "NE20#12"); await bad(add, "first deposit below 1000 units", A, send(A, 1, 1, addData([999n])), "NE20#14"); await bad(add, "two limits for one id", A, send(A, 1, 1, addData([u("1"), u("1")])), "NE20#33");
  let c0 = await bal(usdc, A.address); r = await tx(A, nft, one, send(A, 1, 100, addData([u("1000")]))); ev = r.logs.filter((l) => l.address === x).map((l) => X.interface.parseLog(l)).find((l) => l?.name === "LiquidityAdded");
  eq(add, "first deposit: 100 NFT and 1000 USDC, shares = currency", [...(await state(X, nft, 1)), await nb(X, A.address, 1), c0 - (await bal(usdc, A.address)), ev.args[0]], [u("1000"), 100n, u("1000"), u("1000"), u("1000"), A.address], r.hash);
  r = await tx(A, nft, many, [A.address, x, [2, 3], [10, 10000], addData([u("70"), 1000n])]); eq(add, "two ids at once", [...(await state(X, nft, 2)), ...(await state(X, nft, 3))], [u("70"), 10n, u("70"), 1000n, 10000n, 1000n], r.hash);
  await bad(add, "ids not sorted", A, [A.address, x, [2, 1], [1, 1], addData([u("100"), u("100")])], "NE20#32", many); await bad(add, "the same id twice", A, [A.address, x, [1, 1], [1, 1], addData([u("100"), u("100")])], "NE20#32", many);
  await bad(add, "deposit that would give 0 shares", B, send(B, 3, 1, addData([1000n])), "NE20#39");

  eq("Exchange.getCurrencyReserves/getTotalSupply", "three pools and an id without a pool", [await rd(X, "getCurrencyReserves", [1, 2, 3, 9]), await rd(X, "getTotalSupply", [1, 2, 3, 9])], [[u("1000"), u("70"), 1000n, 0n], [u("1000"), u("70"), 1000n, 0n]]);

  // ---- trades. `solvent`: the exchange holds all reserves and all unpaid fees
  const ids = [1, 2, 3, 4, 5], solvent = async (what, ex = X, people = [C, ARTIST]) => { const have = await bal(usdc, ex.target), reserves = (await rd(ex, "getCurrencyReserves", ids)).reduce((a, b) => a + b, 0n); let owed = 0n; for (const p of people) owed += await rd(ex, "getRoyalties", p); row("solvency", what, have >= reserves + owed && have - reserves - owed <= 2n, `has ${have}, reserves ${reserves}, owed ${owed}`); };
  const trade = async (what, w, list, o = {}) => { // list of [id, amount], amount < 0 sells
    const ex = o.ex ?? X, coll = o.coll ?? nft, lp = o.lp ?? 10n, rf = o.roy ?? 0n, fee = o.fee ?? FEE, who = o.artist ?? ARTIST, selling = list[0][1] < 0n, to = o.to ?? w.address;
    const before = []; let total = 0n, feeSum = 0n, roySum = 0n; const prices = [];
    for (const [id, k0] of list) { const k = k0 < 0n ? -k0 : k0, s = await state(ex, coll, id), b = selling ? sellBase(k, s[0], s[1], lp) : buyBase(k, s[0], s[1], lp), p = part(b, fee), y = part(b, rf); before.push([s, k, b]); prices.push(selling ? b - p - y : b + p + y); total += prices.at(-1); feeSum += p; roySum += y; }
    const idl = list.map((i) => i[0]), kl = before.map((i) => i[1]), getter = selling ? "getPrice_tokenToCurrency" : "getPrice_currencyToToken"; eq("Exchange." + getter, what + ": price = our formula", await rd(ex, getter, idl, kl), prices);
    const fr = [await rd(ex, "getRoyaltiesNumerator", C), await rd(ex, "getRoyaltiesNumerator", who)], cb = await bal(usdc, to), pb = await bal(usdc, w.address), tb = await Promise.all(idl.map((i) => nb(coll, selling ? w.address : to, i)));
    let rr; if (selling) rr = idl.length > 1 ? await tx(w, coll, many, [w.address, ex.target, idl, kl, sellData(total, o.to ?? Z)]) : await tx(w, coll, one, [w.address, ex.target, idl[0], kl[0], sellData(total, o.to ?? Z)]); else rr = await tx(w, ex, "buyTokens", [idl, kl, total + (o.extra ?? 0n), dl(), o.to ?? Z]);
    const got = [], want = []; for (let i = 0; i < idl.length; i++) { const s = await state(ex, coll, idl[i]), [b, k, base] = before[i]; got.push(...s, (await nb(coll, selling ? w.address : to, idl[i])) - tb[i]); want.push(selling ? b[0] - base : b[0] + base, selling ? b[1] + k : b[1] - k, b[2], selling ? -k : k); }
    const extra = o.extra ?? 0n; if (selling) { got.push((await bal(usdc, to)) - cb); want.push(total); } else if (to === w.address) { got.push(pb - (await bal(usdc, w.address))); want.push(total); } else { got.push(pb - (await bal(usdc, w.address)), (await bal(usdc, to)) - cb); want.push(total + extra, extra); }
    got.push((await rd(ex, "getRoyaltiesNumerator", C)) - fr[0], (await rd(ex, "getRoyaltiesNumerator", who)) - fr[1]); want.push(feeSum * 10000n, roySum * 10000n); const ok = String(got) === String(want);
    row(selling ? sell : buy, what, ok, ok ? `${selling ? "received" : "paid"} ${ethers.formatUnits(total, 6)} USDC, platform ${ethers.formatUnits(feeSum, 6)}, royalty ${ethers.formatUnits(roySum, 6)}` : `got ${got}, expected ${want}`, rr.hash); return rr;
  };
  eq("Exchange.getBuyPrice/getSellPrice", "our formula on numbers", [await rd(X, "getBuyPrice", 3, u("1000"), 100), await rd(X, "getSellPrice", 3, 100, u("1000"))], [buyBase(3n, u("1000"), 100n, 10n), sellBase(3n, u("1000"), 100n, 10n)]);
  await no(buy, "late transaction", B, X, "buyTokens", [[1], [1], u("100"), 1, Z], "NE20#19"); await no(buy, "empty list", B, X, "buyTokens", [[], [], u("100"), dl(), Z], "NE20#20"); await no(buy, "zero tokens", B, X, "buyTokens", [[1], [0], u("100"), dl(), Z], "NE20#4"); await no(buy, "id without a pool", B, X, "buyTokens", [[9], [1], u("100"), dl(), Z], "NE20#5"); await no(buy, "the same id twice", B, X, "buyTokens", [[1, 1], [1, 1], u("100"), dl(), Z], "NE20#32");
  const cost = (b) => b + part(b, FEE); let s1 = await state(X, nft, 1); await no(buy, "limit one unit below the price", B, X, "buyTokens", [[1], [5], cost(buyBase(5n, s1[0], s1[1], 10n)) - 1n, dl(), Z], "Panic due to OVERFLOW(17)"); await no(buy, "all tokens of the pool", B, X, "buyTokens", [[1], [100], u("100000"), dl(), Z], "Panic due to DIVIDE_BY_ZERO(18)"); await no(buy, "more tokens than the pool has", B, X, "buyTokens", [[1], [101], u("100000"), dl(), Z], "Panic due to OVERFLOW(17)"); await no(buy, "amounts shorter than ids", B, X, "buyTokens", [[1, 2], [1], u("100"), dl(), Z], "Panic due to ARRAY_RANGE_ERROR(50)"); errors.ERC20InsufficientBalance = new ethers.Interface(["error ERC20InsufficientBalance(address,uint256,uint256)"]).encodeErrorResult("ERC20InsufficientBalance", [B.address, await bal(usdc, B.address), u("99000000")]); await no(buy, "more currency than the buyer has", B, X, "buyTokens", [[1], [1], u("99000000"), dl(), Z], "ERC20InsufficientBalance");
  await trade("5 NFT at the exact limit", B, [[1, 5n]]); await trade("unused currency comes back", B, [[1, 2n]], { extra: u("50") }); await trade("NFT and change go to the named receiver", B, [[1, 1n]], { to: A.address, extra: u("7") }); await trade("two ids at once", B, [[1, 3n], [2, 2n]], { extra: u("1") });
  await bad(sell, "late transaction", B, send(B, 1, 1, sellData(0n, Z, 1)), "NE20#6"); await bad(sell, "zero tokens", B, send(B, 1, 0, sellData()), "NE20#7"); await bad(sell, "id without a pool", B, send(B, 5, 1, sellData()), "NE20#9"); s1 = await state(X, nft, 1); const sb = sellBase(4n, s1[0], s1[1], 10n); await bad(sell, "limit one unit above the price", B, send(B, 1, 4, sellData(sb - part(sb, FEE) + 1n)), "NE20#8"); await bad(sell, "the same id twice", B, [B.address, x, [1, 1], [1, 1], sellData()], "NE20#32", many);
  await trade("4 NFT at the exact limit", B, [[1, -4n]]); await trade("currency goes to the named receiver", B, [[1, -1n]], { to: A.address }); await trade("two ids at once", B, [[1, -2n], [2, -1n]]); await solvent("after purchases and sales");
  await bad("Exchange.onERC1155Received", "plain transfer without instructions", B, send(B, 1, 1, "0x"), "reverted without a reason"); await bad("Exchange.onERC1155Received", "unknown instruction", B, send(B, 1, 1, abi.encode(["bytes4"], ["0x12345678"])), "NE20#27");
  for (const [w, data, why] of [["sale", sellData(), "NE20#22"], ["deposit", addData([u("1")]), "NE20#24"], ["withdrawal", remData([0n], [0n]), "NE20#25"]]) { await no("Exchange.onERC1155Received", `fake ${w} without a transfer`, B, X, "onERC1155Received", [B.address, B.address, 1, 10, data], why); await no("Exchange.onERC1155BatchReceived", `fake ${w} without a transfer`, B, X, "onERC1155BatchReceived", [B.address, B.address, [1], [10], data], why); }
  await no("Exchange.fallback", "ETH sent to the exchange", B, X, null, [], "reverted without a reason", { value: 1000n }); await no("Exchange.fallback", "unknown function", B, X, null, [], "NE20#29", { data: "0xdeadbeef" });

  // ---- second provider
  await no("Exchange.tokens", "NFT collection refuses a stranger", B, nft, one, [A.address, x, 1, 1, addData([u("100")])], "ERC1155#safeTransferFrom: INVALID_OPERATOR"); await tx(A, nft, "setApprovalForAll", [B.address, true]); await bad(add, "an NFT operator cannot spend the owner's currency", B, [A.address, x, 1, 1, addData([u("100")])], "NE20#36"); await tx(A, nft, "setApprovalForAll", [B.address, false]);
  s1 = await state(X, nft, 1); const need = up(7n * s1[0], s1[1]), rounded = (7n * s1[0]) % s1[1] ? 1n : 0n; await bad(add, "price above the limit", B, send(B, 1, 7, addData([need - 1n])), "NE20#13"); await bad(add, "price below the limit", B, send(B, 1, 7, addData([u("1000")], [need + 1n])), "NE20#38");
  c0 = await bal(usdc, B.address); r = await tx(B, nft, one, send(B, 1, 7, addData([need], [need]))); const minted = ((need - rounded) * s1[2]) / s1[0]; eq(add, "second provider pays by the price, shares rounded down", [await nb(X, B.address, 1), c0 - (await bal(usdc, B.address)), ...(await state(X, nft, 1))], [minted, need, s1[0] + need, s1[1] + 7n, s1[2] + minted], r.hash);

  // ---- platform fee for existing exchanges, royalty of a collection without ERC-2981
  r = await tx(A, F, "setPlatformFee", [C, 500]); eq("Factory.setPlatformFee", "5% for all exchanges", await rd(F, "platformFeeInfo"), [C, 500n], r.hash); await trade("platform fee 5%", B, [[1, 2n]], { fee: 500n }); r = await tx(A, F, "setPlatformFee", [Z, 0]); eq("Factory.setPlatformFee", "switched off", await rd(F, "platformFeeInfo"), [Z, 0n], r.hash); await trade("platform fee off", B, [[1, -2n]], { fee: 0n }); r = await tx(A, F, "setPlatformFee", [C, FEE]); eq("Factory.setPlatformFee", "1% again", await rd(F, "platformFeeInfo"), [C, FEE], r.hash);
  const sr = "Exchange.setRoyaltyInfo"; await no(sr, "stranger", B, X, "setRoyaltyInfo", [100, B.address], "DO#2"); await no(sr, "above 25%", A, X, "setRoyaltyInfo", [2501, ARTIST], "NE20#31"); await no(sr, "a royalty without a recipient", A, X, "setRoyaltyInfo", [100, Z], "NE20#35"); r = await tx(A, X, "setRoyaltyInfo", [1000, ARTIST]); eq(sr, "10% to the author", [await rd(X, "getGlobalRoyaltyFee"), await rd(X, "getGlobalRoyaltyRecipient"), ...(await rd(X, "getRoyaltyInfo", 1, 10000))], [1000n, ARTIST, ARTIST, 1000n], r.hash); eq("Exchange.getRoyaltyInfo", "10% of the price", await rd(X, "getRoyaltyInfo", 1, 12345), [ARTIST, 1234n]);
  s1 = await state(X, nft, 1); let g1 = buyBase(3n, s1[0], s1[1], 10n), g2 = sellBase(3n, s1[0], s1[1], 10n); eq("Exchange.getBuyPriceWithRoyalty/getSellPriceWithRoyalty", "price with royalty and fee", [await rd(X, "getBuyPriceWithRoyalty", 1, 3, s1[0], s1[1]), await rd(X, "getSellPriceWithRoyalty", 1, 3, s1[1], s1[0])], [g1 + part(g1, 1000n) + part(g1, FEE), g2 - part(g2, 1000n) - part(g2, FEE)]);
  await trade("royalty 10%", B, [[1, 3n]], { roy: 1000n }); await trade("royalty 10%", B, [[1, -3n]], { roy: 1000n }); await solvent("with royalty");

  // ---- liquidity out
  const out = async (what, w, id, pool, rf, ex = X, coll = nft, by = w) => { const s = await state(ex, coll, id), v = removal(pool, ...s, 10n, rf, FEE), b = [await bal(usdc, w.address), await nb(coll, w.address, id), await nb(ex, w.address, id)], rr = await tx(by, ex, one, [w.address, ex.target, id, pool, remData([v.cur], [v.tok])]); eq(rem, what, [(await bal(usdc, w.address)) - b[0], (await nb(coll, w.address, id)) - b[1], b[2] - (await nb(ex, w.address, id)), ...(await state(ex, coll, id))], [v.cur, v.tok, pool, s[0] - v.cur - v.fees, s[1] - v.tok, s[2] - pool], rr.hash); };
  const lpB = await nb(X, B.address, 1); s1 = await state(X, nft, 1); const part3 = removal(lpB / 3n, ...s1, 10n, 1000n, FEE), xs = (w, id, k, data) => [w.address, x, id, k, data];
  await bad(rem, "late transaction", B, xs(B, 1, 1000, remData([0n], [0n], 1)), "NE20#15", one, X); await bad(rem, "currency limit one unit too high", B, xs(B, 1, lpB / 3n, remData([part3.cur + 1n], [0n])), "NE20#17", one, X); await bad(rem, "token limit one too high", B, xs(B, 1, lpB / 3n, remData([0n], [part3.tok + 1n])), "NE20#18", one, X); await bad(rem, "id without a pool", B, xs(B, 9, 0, remData([0n], [0n])), "NE20#16", one, X); await bad(rem, "more shares than the user has", B, xs(B, 1, lpB + 1n, remData([0n], [0n])), "Panic due to OVERFLOW(17)", one, X); await bad(rem, "no limits given", B, xs(B, 1, 1000, remData([], [])), "Panic due to ARRAY_RANGE_ERROR(50)", one, X); await bad(rem, "the same id twice", A, [A.address, x, [1, 1], [1000, 1000], remData([0n, 0n], [0n, 0n])], "NE20#32", many, X);
  await out("a third of the share; the fraction of an NFT is paid in currency", B, 1, lpB / 3n, 1000n); await bad(rem, "would leave less than 1000 shares", A, xs(A, 3, 1, remData([0n], [0n])), "NE20#34", one, X); await solvent("after a withdrawal with a fraction");
  const s2 = await state(X, nft, 2), s3 = await state(X, nft, 3), v2 = removal(u("35"), ...s2, 10n, 1000n, FEE); c0 = await bal(usdc, A.address); r = await tx(A, X, many, [A.address, x, [2, 3], [u("35"), 1000], remData([v2.cur, 1000n], [v2.tok, 10000n])]); eq(rem, "two ids at once, one of them fully", [(await bal(usdc, A.address)) - c0, ...(await state(X, nft, 3)), (await state(X, nft, 2))[2]], [v2.cur + s3[0], 0n, 0n, 0n, s2[2] - u("35")], r.hash);

  // ---- LP shares as tokens
  const L = "Exchange (LP shares)."; await no(L + "safeTransferFrom", "stranger", B, X, one, [A.address, B.address, 1, 1000, "0x"], "ERC1155#safeTransferFrom: INVALID_OPERATOR"); await no(L + "safeBatchTransferFrom", "stranger", B, X, many, [A.address, B.address, [1], [1000], "0x"], "ERC1155#safeBatchTransferFrom: INVALID_OPERATOR"); let l0 = [await nb(X, A.address, 1), await nb(X, B.address, 1)];
  r = await tx(A, X, one, [A.address, B.address, 1, 5000, "0x"]); eq(L + "safeTransferFrom", "shares moved", await rd(X, "balanceOfBatch", [A.address, B.address], [1, 1]), [l0[0] - 5000n, l0[1] + 5000n], r.hash); eq(L + "balanceOf/balanceOfBatch", "the same numbers", [await nb(X, A.address, 1), await nb(X, B.address, 1)], await rd(X, "balanceOfBatch", [A.address, B.address], [1, 1])); r = await tx(B, X, many, [B.address, A.address, [1, 2], [5000, 0], "0x"]); eq(L + "safeBatchTransferFrom", "shares returned", [await nb(X, A.address, 1), await nb(X, B.address, 1)], l0, r.hash); r = await tx(B, X, "setApprovalForAll", [A.address, true]); eq(L + "setApprovalForAll/isApprovedForAll", "allowed", await rd(X, "isApprovedForAll", B.address, A.address), true, r.hash); await out("by an allowed helper: everything goes to the owner of the shares", B, 1, 100000n, 1000n, X, nft, A); await tx(B, X, "setApprovalForAll", [A.address, false]);

  // ---- paying out fees
  const pay = async (what, w, ex) => { const q = await rd(ex, "getRoyaltiesNumerator", w), b = await bal(usdc, w), z = await rd(ex, "getRoyalties", w), rr = await tx(B, ex, "sendRoyalties", [w]); eq("Exchange.sendRoyalties", what, [(await bal(usdc, w)) - b, await rd(ex, "getRoyaltiesNumerator", w), z > 0n], [q / 10000n, q % 10000n, true], rr.hash); };
  eq("Exchange.getRoyalties/getRoyaltiesNumerator", "the same debt", await rd(X, "getRoyalties", C), (await rd(X, "getRoyaltiesNumerator", C)) / 10000n); await pay("treasury is paid, anyone can call", C, X); await pay("author is paid", ARTIST, X); c0 = await bal(usdc, C); r = await tx(B, X, "sendRoyalties", [C]); eq("Exchange.sendRoyalties", "a second call pays nothing", (await bal(usdc, C)) - c0, 0n, r.hash); await solvent("after the payouts");

  // ---- control of one exchange
  const cp = "Exchange.changeOwnableParent"; await no(cp, "stranger", B, X, "changeOwnableParent", [M.target], "DO#2"); await no(cp, "zero address", A, X, "changeOwnableParent", [Z], "D3"); r = await tx(A, M, "transferOwnership", [B.address]); r = await tx(A, X, "changeOwnableParent", [M.target]); eq(cp, "the owner is now read from the other contract", await rd(X, "getOwner"), B.address, r.hash); await no(sr, "the factory owner after the handover", A, X, "setRoyaltyInfo", [0, Z], "DO#2"); r = await tx(B, X, "changeOwnableParent", [d.factory]); eq(cp, "returned to the factory", await rd(X, "getOwner"), A.address, r.hash);

  // ---- collection with its own royalty (ERC-2981)
  const rt = roy.target; await tx(B, F, "createExchange", [rt, USDC, 10]); const Y = at(await rd(F, "tokensToExchange", rt, USDC, 10), aX), y = Y.target; for (const w of [A, B]) { await tx(w, roy, "batchMintMock", [w.address, [1], [1000], "0x"]); await tx(w, usdc, "approve", [y, MAX]); }
  await tx(A, roy, "setFeeRecipient", [ARTIST]); await tx(A, roy, "setFee", [500]); await no(sr, "a collection with its own royalty", A, Y, "setRoyaltyInfo", [100, ARTIST], "NE20#30"); await tx(A, roy, one, [A.address, y, 1, 50, addData([u("500")])]); const oy = { ex: Y, coll: roy };
  eq("Exchange.getRoyaltyInfo", "ERC-2981: 5% from the collection", await rd(Y, "getRoyaltyInfo", 1, 10000), [ARTIST, 500n]); await trade("ERC-2981 royalty 5%", B, [[1, 3n]], { ...oy, roy: 500n }); await trade("ERC-2981 royalty 5%", B, [[1, -2n]], { ...oy, roy: 500n }); await tx(A, roy, "setFee", [9000]); eq("Exchange.getRoyaltyInfo", "collection asks 90%: cut to 25%", await rd(Y, "getRoyaltyInfo", 1, 10000), [ARTIST, 2500n]); await trade("collection asks 90%, 25% is taken", B, [[1, 2n]], { ...oy, roy: 2500n }); await tx(A, roy, "setFeeRecipient", [Z]); eq("Exchange.getRoyaltyInfo", "collection names nobody: no royalty", await rd(Y, "getRoyaltyInfo", 1, 10000), [Z, 0n]); await trade("collection names nobody", B, [[1, 1n]], oy); await solvent("exchange with ERC-2981", Y);

  // ---- entering the exchange again in the middle of an operation, through a currency that calls the receiver
  const H = await make(aH), E = await make(aE), ht = H.target, et = E.target; await tx(B, F, "createExchange", [t0, ht, 10]); const V = at(await rd(F, "tokensToExchange", t0, ht, 10), aX), v = V.target, e18 = 10n ** 18n;
  await tx(A, nft, "mintMock", [et, 1, 1000, "0x"]); await tx(A, H, "mint", [et, 1000n * e18]); const enc = (c, f, a) => c.interface.encodeFunctionData(f, a), by = (data, k) => enc(nft, one, [et, v, 1, k, data]); await tx(A, E, "call", [ht, enc(H, "approve", [v, MAX])]); await tx(A, E, "call", [t0, by(addData([100n * e18]), 100n)]); await tx(A, E, "call", [ht, enc(H, "hookMe", [])]);
  const ops = { purchase: [v, enc(V, "buyTokens", [[1], [1], 100n * e18, dl(), et])], sale: [t0, by(sellData(0n, et), 1n)], deposit: [t0, by(addData([10n * e18]), 1n)], withdrawal: [v, enc(V, one, [et, v, 1, e18, remData([0n], [0n])])] };
  for (const [o, i] of [["purchase", "purchase"], ["purchase", "sale"], ["purchase", "deposit"], ["purchase", "withdrawal"], ["sale", "purchase"], ["sale", "withdrawal"], ["withdrawal", "purchase"], ["withdrawal", "sale"]]) { await tx(A, E, "arm", ops[i]); r = await tx(A, E, "call", ops[o]); eq("re-entry", `${i} from inside a ${o}`, [await rd(E, "tried"), await rd(E, "entered"), await rd(E, "reason")], [true, false, "ReentrancyGuard: reentrant call"], r.hash); }
  for (const i of Object.keys(ops)) r = await tx(A, E, "call", ops[i]); row("re-entry", "the same four calls work on their own", true, "", r.hash);

  // ---- a currency whose transfer returns nothing, as USDT on Ethereum
  const Q = new ethers.Contract((await deploy(A, aQ, (aQ.abi.find((i) => i.type === "constructor")?.inputs ?? []).map((i) => (i.type === "string" ? "Tether" : 6)))).contractAddress, erc20, provider), nr = "currency without a return value"; await tx(B, F, "createExchange", [t0, Q.target, 5]); const W = at(await rd(F, "tokensToExchange", t0, Q.target, 5), aX), wt = W.target; await tx(A, Q, "mint", [A.address, u("1000")]); await tx(A, Q, "approve", [wt, u("1000")]); r = await tx(A, nft, one, [A.address, wt, 4, 10, addData([u("100")])]); eq(nr, "deposit", (await state(W, nft, 4)), [u("100"), 10n, u("100")], r.hash); c0 = await bal(Q, A.address); r = await tx(A, W, "buyTokens", [[4], [1], u("50"), dl(), Z]); eq(nr, "purchase with change", c0 - (await bal(Q, A.address)), cost(buyBase(1n, u("100"), 10n, 5n)), r.hash); r = await tx(A, nft, one, [A.address, wt, 4, 1, sellData()]); row(nr, "sale", true, "", r.hash); r = await tx(A, W, one, [A.address, wt, 4, u("100"), remData([0n], [10n])]); eq(nr, "withdrawal of everything", await state(W, nft, 4), [0n, 0n, 0n], r.hash); r = await tx(B, W, "sendRoyalties", [C]); row(nr, "fee payout", (await bal(Q, C)) > 0n, await bal(Q, C), r.hash);
  await tx(B, F, "createExchange", [t0, B.address, 10]); await tx(A, nft, one, [A.address, B.address, 1, 1, "0x"]); const K = await rd(F, "tokensToExchange", t0, B.address, 10); await no("currency without code", "deposit refused", A, nft, one, [A.address, K, 1, 1, addData([u("1")])], "Address: call to non-contract");

  // ---- tokens sent directly do not move the price
  s1 = await state(X, nft, 1); r = await tx(B, usdc, "transfer", [x, u("123")]); eq("direct transfer", "USDC sent to the exchange does not change reserves", await state(X, nft, 1), s1, r.hash);

  // ---- everyone leaves
  await out("the second provider takes the whole share", B, 1, await nb(X, B.address, 1), 1000n); await out("the last provider takes the rest", A, 1, await nb(X, A.address, 1), 1000n); await out("the last provider takes the rest", A, 2, await nb(X, A.address, 2), 1000n); await out("ERC-2981 exchange is emptied", A, 1, await nb(Y, A.address, 1), 0n, Y, roy);
  await pay("treasury, last time", C, X); await pay("author, last time", ARTIST, X); await pay("treasury, ERC-2981 exchange", C, Y); await pay("author, ERC-2981 exchange", ARTIST, Y);
  for (const [name, ex, coll, want] of [["main exchange: only the 123 USDC sent by mistake remain", X, nft, u("123")], ["ERC-2981 exchange: empty", Y, roy, 0n]]) { const left = await bal(usdc, ex.target), q = []; for (const id of [1, 2, 3]) q.push(...(await state(ex, coll, id))); row("final state", name, left - want >= 0n && left - want <= 2n && q.every((i) => i === 0n), `USDC left ${left}, reserves and shares ${q}`); }
  r = await tx(A, nft, one, send(A, 1, 10, addData([u("100")]))); eq("final state", "an emptied pool can be opened again", await state(X, nft, 1), [u("100"), 10n, u("100")], r.hash);

  const names = rows.map((i) => i.fn).join(" "), all = [["Factory", aF], ["Exchange", aX]].flatMap(([c, a]) => a.abi.filter((i) => i.type === "function").map((i) => `${c}.${i.name}`)), miss = all.filter((f) => !names.includes(f.split(".")[1])); console.log("functions in the ABI:", all.length, "never named in the table:", miss.join(", ") || "none");
  const failed = rows.filter((i) => !i.ok).length; console.log("ETH used:", ethers.formatEther(eth0 - (await eth(A.address)) - (await eth(B.address))));
  fs.writeFileSync(path.join(OUT, "421614-check.json"), JSON.stringify({ date: new Date().toISOString(), factory: d.factory, exchanges: { main: x, erc2981: y, reentry: v, noReturn: wt }, nft: t0, nftErc2981: rt, metadata: M.target, passed: rows.length - failed, failed, rows }, null, 1) + "\n"); console.log(`passed ${rows.length - failed}, failed ${failed}`); process.exitCode = failed ? 1 : 0;
}
(process.argv[2] === "deploy" ? doDeploy() : check()).catch((e) => { console.error("STOPPED:", e.shortMessage ?? e.message, (e.stack ?? "").split("\n").filter((l) => l.includes("nft-swap.cjs")).join("")); process.exitCode = 2; });
