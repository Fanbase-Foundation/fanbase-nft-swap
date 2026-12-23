// Helpers for checks on a testnet with real transactions.
// CHAIN picks the testnet (default Arbitrum Sepolia, 421614); RPC_URL overrides its node (a local fork
// for rehearsal); OUT is the folder for the result files, named <chain id>[-<kind>].json.
// Keys come from tickets-contracts/.env and are never printed.
const fs = require("node:fs"), path = require("node:path");
const T = path.resolve(__dirname, "../../tickets-contracts");
const { ethers } = require(path.join(T, "node_modules/ethers"));
// the testnets of the networks planned for the launch; weth is the wrapped native coin of the network
const NETS = {
  421614: { name: "Arbitrum Sepolia", rpc: "https://sepolia-rollup.arbitrum.io/rpc", weth: "0x980B62Da83eFf3D4576C647993b0c1D7faf17c73", explorer: "https://sepolia.arbiscan.io" },
  11155111: { name: "Sepolia", rpc: "https://ethereum-sepolia-rpc.publicnode.com", weth: "0x7b79995e5f793A07Bc00c21412e50Ecae098E7f9", explorer: "https://sepolia.etherscan.io" },
  11155420: { name: "OP Sepolia", rpc: "https://sepolia.optimism.io", weth: "0x4200000000000000000000000000000000000006", explorer: "https://sepolia-optimism.etherscan.io" },
  97: { name: "BNB Chain testnet", rpc: "https://bsc-testnet-rpc.publicnode.com", weth: "0xae13d989daC2f0dEbFf460aC112a837C89BAa7cd", explorer: "https://testnet.bscscan.com" },
  43113: { name: "Avalanche Fuji", rpc: "https://api.avax-test.network/ext/bc/C/rpc", weth: "0xd00ae08403B9bbb9124bB305C09058E32C39A48c", explorer: "https://testnet.snowtrace.io" },
};
const CHAIN = Number(process.env.CHAIN || 421614), NET = NETS[CHAIN];
if (!NET) throw Error("unknown CHAIN " + CHAIN);
const RPC = process.env.RPC_URL || NET.rpc, WETH = NET.weth;
// result file of this testnet: NAME("-check") -> <chain id>-check.json
const NAME = (kind = "") => `${CHAIN}${kind}.json`;
// test tokens of this testnet (fanbase-token/testnet/tokens.cjs): USDC with 6 decimals, USDT with 18, Dev.Fanbase
const TOKENS = path.resolve(__dirname, "../../fanbase-token/deployments", NAME("-faucet"));
const tok = fs.existsSync(TOKENS) ? JSON.parse(fs.readFileSync(TOKENS, "utf8")) : {};
const USDC = tok.usdc, USDT = tok.usdt, DEV = tok.devFanbase;
const env = Object.fromEntries(fs.readFileSync(path.join(T, ".env"), "utf8").split("\n").map((l) => l.match(/^(\w+)=["']?([^"'\s]+)/)).filter(Boolean).map((m) => [m[1], m[2]]));
const provider = new ethers.JsonRpcProvider(RPC, CHAIN, { staticNetwork: true, batchMaxCount: 1, polling: true, pollingInterval: 400 });
const A = new ethers.Wallet(env.DEPLOYER_PRIVATE_KEY, provider), B = new ethers.Wallet(env.SALE_SIGNER_PRIVATE_KEY, provider);
const Cs = new ethers.Wallet(env.OPERATOR_PRIVATE_KEY), C = Cs.address; // only receives and signs, sends nothing
const art = (p) => JSON.parse(fs.readFileSync(p, "utf8"));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const n = {}, rows = [];
let at = "latest";

// reads are pinned to the block of the last transaction; a lagging public node is asked again
async function retry(f) {
  for (let i = 0; ; i++) {
    try { return await f(); } catch (e) {
      if ((e.code === "CALL_EXCEPTION" && (e.reason || e.data !== null)) || i > 14) throw e;
      await sleep(400 * (i + 1));
    }
  }
}
const start = async () => { at = await provider.getBlockNumber(); };
const rd = (c, f, ...a) => retry(() => c.getFunction(f).staticCall(...a, { blockTag: at }));
const eth = (a) => retry(() => provider.getBalance(a, at));
const code = (a) => retry(() => provider.getCode(a, at));
// a block that a lagging node may not have yet: asked again until it comes
async function blockAt(n) {
  for (let i = 0; i < 40; i++) { const b = await provider.getBlock(n).catch(() => null); if (b) return b; await sleep(500 * (i + 1)); }
  throw Error("no block " + n);
}
const now = async () => (await blockAt(at)).timestamp;

function row(fn, what, ok, detail = "", tx = "") {
  rows.push({ fn, what, ok, detail: String(detail), tx, fail: false });
  console.log(ok ? "ok  " : "FAIL", fn, "|", what, detail === "" ? "" : "| " + detail, tx);
}
const eq = (fn, what, got, want, tx) => {
  const ok = String(got) === String(want);
  row(fn, what, ok, ok ? String(got).slice(0, 120) : `got ${got}, expected ${want}`, tx);
};

// the fee of a transaction: Arbitrum ignores the priority fee, BNB Chain has no base fee
async function fees() {
  const base = (await retry(() => provider.getBlock("latest"))).baseFeePerGas;
  if (CHAIN === 421614) return { maxFeePerGas: base * 2n, maxPriorityFeePerGas: 0n };
  const d = await retry(() => provider.getFeeData());
  if (!base || d.maxPriorityFeePerGas == null) return { gasPrice: d.gasPrice };
  return { maxFeePerGas: base * 2n + d.maxPriorityFeePerGas, maxPriorityFeePerGas: d.maxPriorityFeePerGas };
}
// the gas limit: on the other testnets the public nodes estimate on an older state, and Sepolia prices
// gas by newer rules than the estimate; unused gas is not paid
const pad = (g) => (CHAIN === 421614 ? (g * 13n) / 10n + 100000n : g * 2n + 300000n);
async function mined(w, req) {
  n[w.address] ??= await provider.getTransactionCount(w.address, "latest");
  const t = await w.sendTransaction({ ...req, nonce: n[w.address], ...(await fees()) });
  n[w.address]++;
  let r;
  for (let i = 0; !r && i < 600; i++) {
    r = await provider.getTransactionReceipt(t.hash).catch(() => null);
    if (!r) await sleep(300);
  }
  if (!r) throw Error("no receipt " + t.hash);
  at = r.blockNumber;
  return r;
}
// an estimate of a call that must succeed is asked again when a lagging node says it fails
async function estimate(req, from) {
  for (let i = 0; ; i++) {
    try { return await retry(() => provider.estimateGas({ ...req, from })); } catch (e) {
      if (e.code !== "CALL_EXCEPTION" || i > 5) throw e;
      await sleep(1500 * (i + 1));
    }
  }
}
async function tx(w, c, f, args, o = {}) {
  const req = await c.getFunction(f).populateTransaction(...args, o);
  const g = await estimate(req, w.address);
  const r = await mined(w, { ...req, gasLimit: pad(g) });
  if (r.status !== 1) throw Error(`${f} reverted ${r.hash}, gas used ${r.gasUsed}, estimated ${g}`);
  return r;
}
const errors = {}; // name of a custom error -> its data, filled by the scenario
// a call that must fail: the reason is read from a simulation, then the transaction is really sent and must revert
async function no(fn, what, w, c, f, args, reason, o = {}) {
  const req = f ? await c.getFunction(f).populateTransaction(...args) : { to: c.target };
  // a public node behind a balancer can answer from a node that has not seen the last block yet: an answer
  // other than the expected one is asked again
  let got = null;
  for (let i = 0; i < 8; i++) {
    got = null;
    try { await provider.call({ ...req, ...o, from: w.address, blockTag: at }); got = "SUCCEEDED"; } catch (e) {
      if (e.code === "CALL_EXCEPTION") got = (e.reason === "require(false)" ? "reverted without a reason" : e.reason) ?? (e.data && e.data !== "0x" ? e.data : "reverted without a reason");
      else if (/opcode|revert/i.test(e.message)) got = "reverted without a reason";
    }
    if (got === reason || got === errors[reason]) break;
    await sleep(700 * (i + 1));
  }
  const r = await mined(w, { ...req, gasLimit: 1500000n, ...o }), ok = r.status === 0 && (got === reason || got === errors[reason]);
  row(fn, what, ok, ok ? got : `got ${got}, expected ${reason}, status ${r.status}`, r.hash);
  rows.at(-1).fail = true;
}
async function deploy(w, a, args = []) {
  const req = await new ethers.ContractFactory(a.abi, a.bytecode.object ?? a.bytecode, w).getDeployTransaction(...args);
  const g = await estimate(req, w.address);
  const r = await mined(w, { ...req, gasLimit: pad(g) });
  if (r.status !== 1) throw Error("deploy failed " + r.hash);
  return r;
}
// the code on chain with the immutable values cut out, and those values
async function stripped(addr, artifact) {
  let have = (await code(addr)).slice(2);
  const values = new Set();
  for (const refs of Object.values(artifact.deployedBytecode.immutableReferences ?? {})) for (const { start: s, length: l } of refs) {
    values.add(BigInt("0x" + have.slice(s * 2, (s + l) * 2)));
    have = have.slice(0, s * 2) + "0".repeat(l * 2) + have.slice((s + l) * 2);
  }
  return { same: "0x" + have === artifact.deployedBytecode.object, values };
}
module.exports = { CHAIN, NET, NAME, WETH, USDC, USDT, DEV, fees, pad, estimate, blockAt, fs, path, T, ethers, provider, A, B, C, Cs, art, rows, start, rd, eth, code, now, row, eq, tx, no, errors, deploy, stripped };
