// Exercises the delivered file via file:// with an offline browser context.
const { chromium } = require('playwright-core');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const file = process.argv[2] || '/mnt/data/Go-Bull-Smart-Engine.html';

async function run() {
  const local = require('@sparticuz/chromium');
  const executable = local.default || local;
  executable.setGraphicsMode = false;
  const browser = await chromium.launch({executablePath: await executable.executablePath(), args: executable.args});
  try {
    const page = await browser.newPage({ viewport: { width: 1366, height: 900 }, offline: true });
    const requests = [], errors = [];
    page.setDefaultTimeout(15000);
    page.on('request', request => { if (!request.url().startsWith('file:')) requests.push(request.url()); });
    page.on('pageerror', e => errors.push(e.message));
    await page.goto(pathToFileURL(path.resolve(file)).href);
    assert.equal(await page.evaluate(()=>document.querySelectorAll("[id]").length === new Set([...document.querySelectorAll("[id]")].map(el=>el.id)).size), true);
    assert.match(await page.textContent("#source-info"), /Subscription-Userinfo/);
    assert.match(await page.textContent("#suggestions"), /Smart-Test-URL/);
    assert.deepEqual(errors, []);
    assert.deepEqual(await page.evaluate(()=>[...document.links].filter(a=>!a.download && (!a.hash || !document.getElementById(a.hash.slice(1)))).map(a=>a.href)),[]);
    const check = (args, fn) => page.evaluate(fn,args);
    const valid = [
      'https://sub.example.org/feed',
      'https://sub.example.org:8443/path%2Ftoken?x=a+b&url=%23value&x=b%20c',
      'https://[2001:db8::1]:443/api', 'https://192.0.2.1/sub', 'https://xn--e1afmkfd.xn--p1ai/',
      'https://a.example/sub/%D1%82%D0%B5%D1%81%D1%82',
      'https://example.org/a!$&\'()*+,;=',
      'https://example.org/'.padEnd(8192,'x')
    ];
    const invalid = [
      '', 'http://sub.example.org/', 'ss://example.org','file:///local','https:/path','https://',
      'https://@example.org/','https://user:secret@example.org/','https://x%40y.example/',
      'https:///empty','https://:443/','https://example.org:0/','https://example.org:65536/',
      'https://example.org:bad','https://example.org:','https://[bogus]/','https://127.1/',
      'https://300.0.0.1/','https://example..org','https://-host.example/','https://x_y.org',
      'https://example.org/#secret','https://example.org/#','https://example.org/secret%0D',
      'https://example.org/x y','https://example.org%2Fa','https://example.org/\\path',
      'https://example.org/%zz','https://example.org/'.padEnd(8193,'x'),
      'https://example.org./','https://0x7f000001/','https://example.org/%5c',
      'https://example.org/"><img src=x>','https://example.org/%00'
    ];
    assert.deepEqual(await check(valid, arr => arr.map(url=>decodeURIComponent(importLink(url).split('?url=')[1]))), valid);
    assert.deepEqual(await check(invalid, arr => arr.filter(url=>{try {importLink(url);return true;} catch {return false;}})), []);
    const field = page.locator('#source');
    await field.fill('https://example.org/sub/demo-001?group=mobile&lang=ru');
    const expected = 'gobullscope://import?url=https%3A%2F%2Fexample.org%2Fsub%2Fdemo-001%3Fgroup%3Dmobile%26lang%3Dru';
    const result = page.locator('#result');
    assert.equal(await result.textContent(),expected);
    // Intercept the clipboard boundary to check exact content without using the host clipboard.
    await page.evaluate(()=>Object.defineProperty(navigator,'clipboard',{value:{writeText:async text=>{window.copied=text;}}}));
    await page.click('#grab');
    assert.equal(await page.evaluate(()=>window.copied), expected);
    await page.click('#tab-html');
    await page.click('#grab');
    assert.equal(await page.evaluate(()=>window.copied), '<a href="'+expected+'" rel="noreferrer">Открыть в Go Bull Smart Engine</a>');
    await field.fill('https://user:secret@example.org/');
    assert.equal(await result.textContent(),'');
    assert.equal(await page.isDisabled('#grab'),true);
    assert.equal((await page.textContent('#warning')).includes('secret'),false);
    await page.click('#sample');
    await page.click('#tab-link');
    await page.click('#find');
    await page.fill('#query','If-None-Match');
    await page.click('#matches a[href="#http"]');
    assert.equal(new URL(page.url()).hash,'#http');
    await page.click('#http .take');
    assert.match(await page.evaluate(()=>window.copied),/^GET /);
    await page.keyboard.press('/');
    await page.fill('#query','<img src=x>');
    assert.equal(await page.locator('#matches img').count(),0);
    await page.keyboard.press('Escape');
    for (const filename of ['example.conf','module.txt']) {
      const [download] = await Promise.all([page.waitForEvent('download'),page.click('a[download="'+filename+'"]')]);
      assert.equal(download.suggestedFilename(),filename);
      assert.deepEqual(await fs.readFile(await download.path()), await fs.readFile(path.join(__dirname,'../../Documentation/Providers',filename)));
    }
    for (const width of [320,390,640,768,1024,1366]) {
      await page.setViewportSize({width,height:800});
      assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),width);
    }
    await page.setViewportSize({width:390,height:844});
    await page.click('#menu');
    await page.click('#toc a[href="#config"]');
    assert.equal(new URL(page.url()).hash,'#config');
    assert.equal(await page.isVisible('#toc'), false);
    assert.deepEqual(requests,[]);
    assert.deepEqual(errors,[]);
    console.log('PASS:', valid.length, 'valid,',invalid.length, 'rejected, link + HTML, search, contents, downloads, 6 widths, 0 remote requests');
  } finally { await browser.close(); }
}
run().catch(e=>{console.error(e);process.exitCode=1;});
