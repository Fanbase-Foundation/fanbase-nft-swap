// Helpers for checks on Arbitrum Sepolia with real transactions.
// RPC_URL overrides the network (a local fork for rehearsal); OUT is the folder for the result files.
// Keys come from tickets-contracts/.env and are never printed.
const fs = require("node:fs"), path = require("node:path");
const T = path.resolve(__dirname, "../../tickets-contracts");
const { ethers } = require(path.join(T, "node_modules/ethers"));
const RPC = process.env.RPC_URL || "https://sepolia-rollup.arbitrum.io/rpc";
const env = Object.fromEntries(fs.readFileSync(path.join(T, ".env"), "utf8").split("\n").map((l) => l.match(/^(\w+)=["']?([^"'\s]+)/)).filter(Boolean).map((m) => [m[1], m[2]]));
const provider = new ethers.JsonRpcProvider(RPC, 421614, { staticNetwork: true, batchMaxCount: 1, polling: true, pollingInterval: 400 });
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
      if ((e.code === "CALL_EXCEPTION" && (e.reason || e.data !== null)) || i > 8) throw e;
      await sleep(400 * (i + 1));
    }
  }
}
const start = async () => { at = await provider.getBlockNumber(); };
const rd = (c, f, ...a) => retry(() => c.getFunction(f).staticCall(...a, { blockTag: at }));
const eth = (a) => retry(() => provider.getBalance(a, at));
const code = (a) => retry(() => provider.getCode(a, at));
const now = async () => (await retry(() => provider.getBlock(at))).timestamp;

function row(fn, what, ok, detail = "", tx = "") {
  rows.push({ fn, what, ok, detail: String(detail), tx, fail: false });
  console.log(ok ? "ok  " : "FAIL", fn, "|", what, detail === "" ? "" : "| " + detail, tx);
}
const eq = (fn, what, got, want, tx) => {
  const ok = String(got) === String(want);
  row(fn, what, ok, ok ? String(got).slice(0, 120) : `got ${got}, expected ${want}`, tx);
};

async function mined(w, req) {
  n[w.address] ??= await provider.getTransactionCount(w.address, "latest");
  const base = (await retry(() => provider.getBlock("latest"))).baseFeePerGas; // Arbitrum ignores the priority fee
  const t = await w.sendTransaction({ ...req, nonce: n[w.address], maxFeePerGas: base * 2n, maxPriorityFeePerGas: 0n });
  n[w.address]++;
  let r;
  for (let i = 0; !r && i < 150; i++) {
    r = await provider.getTransactionReceipt(t.hash).catch(() => null);
    if (!r) await sleep(300);
  }
  if (!r) throw Error("no receipt " + t.hash);
  at = r.blockNumber;
  return r;
}
async function tx(w, c, f, args, o = {}) {
  const req = await c.getFunction(f).populateTransaction(...args, o);
  const g = await retry(() => provider.estimateGas({ ...req, from: w.address }));
  const r = await mined(w, { ...req, gasLimit: (g * 13n) / 10n + 100000n });
  if (r.status !== 1) throw Error(`${f} reverted ${r.hash}, gas used ${r.gasUsed}, estimated ${g}`);
  return r;
}
const errors = {}; // name of a custom error -> its data, filled by the scenario
// a call that must fail: the reason is read from a simulation, then the transaction is really sent and must revert
async function no(fn, what, w, c, f, args, reason, o = {}) {
  const req = f ? await c.getFunction(f).populateTransaction(...args) : { to: c.target };
  let got = null;
  for (let i = 0; i < 6 && got === null; i++) {
    try { await provider.call({ ...req, ...o, from: w.address, blockTag: at }); got = "SUCCEEDED"; } catch (e) {
      if (e.code === "CALL_EXCEPTION") got = (e.reason === "require(false)" ? "reverted without a reason" : e.reason) ?? (e.data && e.data !== "0x" ? e.data : "reverted without a reason");
      else if (/opcode|revert/i.test(e.message)) got = "reverted without a reason";
      else await sleep(500);
    }
  }
  const r = await mined(w, { ...req, gasLimit: 1500000n, ...o }), ok = r.status === 0 && (got === reason || got === errors[reason]);
  row(fn, what, ok, ok ? got : `got ${got}, expected ${reason}, status ${r.status}`, r.hash);
  rows.at(-1).fail = true;
}
async function deploy(w, a, args = []) {
  const req = await new ethers.ContractFactory(a.abi, a.bytecode.object ?? a.bytecode, w).getDeployTransaction(...args);
  const g = await retry(() => provider.estimateGas({ ...req, from: w.address }));
  const r = await mined(w, { ...req, gasLimit: (g * 13n) / 10n });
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
module.exports = { fs, path, T, ethers, provider, A, B, C, Cs, art, rows, start, rd, eth, code, now, row, eq, tx, no, errors, deploy, stripped };
