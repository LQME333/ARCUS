// Tests of the HarmonyOS app that run on this computer, without a device: node scripts/test-harmony.mjs
// They use the real .ets sources (see harmonyOS/test/kit.cjs), free ports and a temporary folder that is removed.
import { fork } from 'node:child_process';
import { existsSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const folder = fileURLToPath(new URL('../harmonyOS/test/', import.meta.url));
const suites = ['units', 'transfer', 'receive', 'arcusonly', 'hotspot', 'nochat', 'web', 'runtime'];
const LIMIT = 60000;

const [major, minor] = process.versions.node.split('.').map(Number);
if (major < 22 || (major === 22 && minor < 13)) {
  console.error(`These tests need Node.js 22.13 or newer (this is ${process.versions.node}).`);
  process.exit(2);
}
const deveco = process.env.DEVECO_HOME || '/Applications/DevEco-Studio.app/Contents';
const typescript = process.env.ARCUS_TYPESCRIPT || join(deveco, 'tools/hvigor/hvigor/node_modules/typescript');
if (!existsSync(join(typescript, 'package.json'))) {
  console.error(`TypeScript not found in ${typescript}\nInstall DevEco Studio, or set DEVECO_HOME to its Contents folder, ` +
    'or set ARCUS_TYPESCRIPT to the full path of a "typescript" package folder.');
  process.exit(2);
}

const root = mkdtempSync(join(tmpdir(), 'arcus-harmony-'));
let child;
const clean = () => { child?.kill('SIGKILL'); rmSync(root, { recursive: true, force: true, maxRetries: 3 }); };
for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, () => { clean(); process.exit(130); });

function run(suite) {
  return new Promise(resolve => {
    let result, output = '', late = false;
    child = fork(join(folder, suite + '.cjs'), [], { silent: true, execArgv: ['--no-warnings'],
      env: { ...process.env, ARCUS_TYPESCRIPT: typescript, ARCUS_TEST_TMP: mkdtempSync(join(root, suite + '-')) } });
    const timer = setTimeout(() => { late = true; child.kill('SIGKILL'); }, LIMIT);
    child.stdout.on('data', data => { output += data; });
    child.stderr.on('data', data => { output += data; });
    child.on('message', message => { result = message; });
    child.on('close', code => {
      clearTimeout(timer);
      result ??= { passed: 0, failed: [late ? `no result after ${LIMIT / 1000} s` : `ended without a result (code ${code})`] };
      resolve({ ...result, output: output.trim().slice(-2000) });
    });
  });
}

let failures = 0;
try {
  for (const suite of suites) {
    const started = Date.now();
    const { passed, failed, output } = await run(suite);
    failures += failed.length;
    console.log(`${failed.length ? 'FAIL' : 'ok  '} ${suite.padEnd(10)} ${String(passed).padStart(3)} passed, ` +
      `${failed.length} failed (${((Date.now() - started) / 1000).toFixed(1)} s)`);
    for (const name of failed) console.log('     - ' + name);
    if (failed.length && output) console.log(output);
  }
} finally { clean(); }
process.exitCode = failures ? 1 : 0;
