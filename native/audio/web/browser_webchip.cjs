// browser_webchip.cjs — the Chromium driver of the web-chip browser check (native/audio/web, port-117).
//
// Loads the exported page in headless Chromium (playwright-core + the ms-playwright chromium build), echoes every
// console line and page error to stdout as `type: text`, and stops at the scene's terminal line (webchip done /
// webchip stopped / webchip REFUSED / webchip error) or after the timeout. Prints one summary line
// `driver done=<bool> console_errors=<n> page_errors=<n> wall_s=<s>` at the end — the console error count is a
// diagnostic (webchip.py prints it, never blocks on it).
//
//   node browser_webchip.cjs <url> <timeout-seconds>
//
// Overrides: WEBCHIP_CHROMIUM (the chrome binary), WEBCHIP_PLAYWRIGHT (playwright-core's directory).
const CHROMIUM = process.env.WEBCHIP_CHROMIUM;
const PLAYWRIGHT = process.env.WEBCHIP_PLAYWRIGHT;
if (!CHROMIUM) {
  console.error('browser_webchip: refusing, WEBCHIP_CHROMIUM is not set (the chrome binary path)');
  process.exit(2);
}
if (!PLAYWRIGHT) {
  console.error('browser_webchip: refusing, WEBCHIP_PLAYWRIGHT is not set (the playwright-core directory)');
  process.exit(2);
}
const url = process.argv[2];
const seconds = parseFloat(process.argv[3] || '180');
const TERMINALS = ['webchip done', 'webchip stopped', 'webchip REFUSED', 'webchip error'];

(async () => {
  const { chromium } = require(PLAYWRIGHT);
  const browser = await chromium.launch({
    executablePath: CHROMIUM,
    headless: true,
    args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist', '--enable-webgl',
           '--no-sandbox', '--autoplay-policy=no-user-gesture-required'],
  });
  const page = await browser.newPage();
  let done = false, fatal = false, errors = 0, pageErrors = 0;
  page.on('console', (m) => {
    const t = m.text();
    console.log(`${m.type()}: ${t}`);
    if (m.type() === 'error') errors += 1;
    if (TERMINALS.some((k) => t.includes(k))) done = true;
  });
  page.on('pageerror', (e) => {
    pageErrors += 1;
    console.log(`pageerror: ${e.message}`);
    // the engine dying at side-module load (a library that is not wasm) never reaches the scene: stop at once
    if (/wasm magic|abort\(|RuntimeError/.test(e.message)) fatal = true;
  });
  const t0 = Date.now();
  await page.goto(url, { waitUntil: 'load', timeout: 60000 });
  while (!done && !fatal && Date.now() - t0 < seconds * 1000) await new Promise((r) => setTimeout(r, 500));
  console.log(`driver done=${done} fatal=${fatal} console_errors=${errors} page_errors=${pageErrors} wall_s=${((Date.now() - t0) / 1000).toFixed(1)}`);
  await browser.close();
  process.exit(done ? 0 : 3);
})();
