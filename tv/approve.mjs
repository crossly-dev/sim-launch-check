// Approves a TV's sign-in code the way a person does: signs the review account in on the website with its
// password, opens the address the TV shows, and presses Approve.
//
//   EMAIL=… PASSWORD=… node approve.mjs <user code | address with the code>
//
// Prints page paths and button names only: never the account, the password, a cookie or a token.
// Exit 0 = approved. Exit 2 = sign-in did not complete (see the printed reason). Exit 3 = no Approve button.
import { createRequire } from 'node:module';

const require = createRequire(process.env.PLAYWRIGHT_FROM || import.meta.url);
const { chromium } = require('playwright');

const ORIGIN = process.env.SITE_ORIGIN || 'https://crossly.net';
const EMAIL = process.env.EMAIL || '';
const PASSWORD = process.env.PASSWORD || '';
const arg = process.argv[2] || '';
if (!EMAIL || !PASSWORD || !arg) {
  console.log('usage: EMAIL=… PASSWORD=… node approve.mjs <user code | address>');
  process.exit(64);
}
const target = /^https?:\/\//.test(arg) ? arg : `${ORIGIN}/device?user_code=${encodeURIComponent(arg)}`;
if (new URL(target).origin !== ORIGIN) {
  console.log('refusing an address outside ' + ORIGIN);
  process.exit(64);
}
const DEBUG = process.env.APPROVE_DEBUG === '1';

const redact = (text) =>
  String(text)
    .split(EMAIL).join('<account>')
    .split(PASSWORD).join('<password>')
    .replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, '<email>')
    .replace(/\s+/g, ' ');
const safeUrl = (u) => {
  try {
    const x = new URL(u);
    const names = [...x.searchParams.keys()];
    return `${x.origin}${x.pathname}${names.length ? `?${names.map((n) => `${n}=…`).join('&')}` : ''}`;
  } catch {
    return '<not a url>';
  }
};
const bodyText = async (page, n = 400) => redact(await page.innerText('body').catch(() => '')).slice(0, n);
const controls = async (page) =>
  redact(
    JSON.stringify(
      await page
        .evaluate(() =>
          [...document.querySelectorAll('input,button,a[role=button]')]
            .filter((e) => e.offsetParent !== null)
            .slice(0, 40)
            .map((e) =>
              e.tagName === 'INPUT'
                ? `input[type=${e.type} name=${e.name} placeholder=${e.placeholder}]`
                : `button[${(e.innerText || e.getAttribute('aria-label') || '').trim().slice(0, 40)}]`,
            ),
        )
        .catch(() => []),
    ),
  );

const browser = await chromium.launch({
  headless: true,
  args: ['--disable-gpu'],
  // BROWSER_CHANNEL=chrome uses the machine's own Chrome (the CI runners have one) instead of a downloaded browser.
  ...(process.env.BROWSER_CHANNEL ? { channel: process.env.BROWSER_CHANNEL } : {}),
});
let code = 1;
try {
  const ctx = await browser.newContext({
    viewport: { width: 1280, height: 900 },
    userAgent:
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
  });
  const page = await ctx.newPage();
  const visible = (loc) => loc.first().isVisible().catch(() => false);
  const signedIn = () =>
    page.evaluate(async () => (await fetch('/api/auth/me', { credentials: 'include' })).status).catch(() => 0);

  // 1. Sign in on the website with the password.
  await page.goto(`${ORIGIN}/login`, { waitUntil: 'domcontentloaded' });
  const email = page.locator('input[type=email], input[name=identifier], input[name=email], input[autocomplete~=username]');
  await email.first().waitFor({ state: 'visible', timeout: 45000 });
  if (DEBUG) console.log('login page controls: ' + (await controls(page)));
  await email.first().fill(EMAIL);
  const pw = page.locator('input[type=password]');
  for (let i = 0; i < 6 && !(await visible(pw)); i++) {
    const usePassword = page.getByText(/use (a |your )?password/i);
    if (await visible(usePassword)) await usePassword.first().click().catch(() => {});
    else {
      const next = page.getByRole('button', { name: /^(continue|next|sign in)$/i });
      if (await visible(next)) await next.first().click().catch(() => {});
    }
    await page.waitForTimeout(1500);
  }
  if (!(await visible(pw))) {
    console.log('SIGN-IN: no password field. controls: ' + (await controls(page)));
    console.log('page: ' + safeUrl(page.url()) + ' text: ' + (await bodyText(page)));
    process.exitCode = 2;
    throw new Error('no password field');
  }
  await pw.first().fill(PASSWORD);
  if (DEBUG) console.log('password step controls: ' + (await controls(page)));
  // The page has a "Sign in" tab and a "Sign in" submit: take the form's own submit, or Enter in the field.
  const submit = page.locator('form:has(input[type=password]) button[type=submit]');
  if (await visible(submit)) await submit.first().click();
  else await pw.first().press('Enter');
  let me = 0;
  for (let i = 0; i < 30; i++) {
    await page.waitForTimeout(1500);
    if (!new URL(page.url()).pathname.startsWith('/login')) {
      me = await signedIn();
      if (me === 200) break;
    }
  }
  if (me !== 200) me = await signedIn();
  console.log('1. signed in on the website: GET /api/auth/me -> ' + me + ' at ' + safeUrl(page.url()));
  if (me !== 200) {
    console.log('SIGN-IN did not complete. controls: ' + (await controls(page)));
    console.log('text: ' + (await bodyText(page, 600)));
    process.exitCode = 2;
    throw new Error('not signed in');
  }

  // 2. The address the TV shows.
  await page.goto(target, { waitUntil: 'domcontentloaded' });
  const onApproval = () => {
    const u = new URL(page.url());
    return u.pathname === '/device' && u.searchParams.has('device_challenge');
  };
  for (let i = 0; i < 40 && !onApproval(); i++) {
    await page.waitForTimeout(1000);
    if (i === 10 || i === 25) {
      // Atlas's own code page asks to confirm the code before it hands over to Crossly's approval screen.
      console.log('   waiting at ' + safeUrl(page.url()) + ' controls: ' + (await controls(page)));
      const go = page.getByRole('button', { name: /^(continue|confirm|submit|next)$/i });
      if (await visible(go)) await go.first().click().catch(() => {});
    }
  }
  if (!onApproval()) {
    console.log('NEVER reached the approval screen. at ' + safeUrl(page.url()) + ' text: ' + (await bodyText(page, 600)));
    process.exitCode = 3;
    throw new Error('no approval screen');
  }
  const approve = page.getByRole('button', { name: /^Approve$/ });
  try {
    await approve.waitFor({ state: 'visible', timeout: 30000 });
  } catch {
    console.log('NO Approve button. text: ' + (await bodyText(page, 800)));
    process.exitCode = 3;
    throw new Error('no approve button');
  }
  console.log('2. approval screen: ' + (await bodyText(page, 700)));
  await approve.click();
  await page.waitForURL((u) => u.pathname !== '/device', { timeout: 30000 }).catch(() => {});
  await page.waitForTimeout(3000);
  console.log('3. after Approve: ' + safeUrl(page.url()) + ' text: ' + (await bodyText(page, 200)));
  code = 0;
} catch (err) {
  console.log('approve.mjs stopped: ' + redact(err?.message ?? err).slice(0, 300));
} finally {
  await browser.close();
}
process.exit(code === 0 ? 0 : process.exitCode || 1);
