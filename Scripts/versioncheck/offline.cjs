// 只打开本次快照中的静态页。日志章节按设计不在搜索范围内。
const { chromium } = require('playwright');
const { pathToFileURL } = require('node:url');
const assert = require('node:assert/strict');

async function check(file, version) {
  const browser = await chromium.launch({ channel: 'msedge', headless: true });
  try {
    const page = await browser.newPage({ offline: true });
    page.setDefaultTimeout(10000);
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    await page.goto(pathToFileURL(file).href, { waitUntil: 'domcontentloaded' });
    const search = page.locator('#docSearchInput');
    for (const word of ['自定义截图', 'ConfLevel', '目标标记']) {
      await search.fill(word);
      await page.locator('.search-result-item').filter({ hasText: word }).first().click();
      await page.locator('.doc-search-mark:visible').filter({ hasText: word }).first().waitFor();
      await page.waitForFunction(() => [...document.images].some(
        img => img.offsetWidth && img.complete && img.naturalWidth > 0));
      console.log(word, '高亮和图片加载通过');
    }
    await search.fill('');
    await page.getByText('更新日志', { exact: true }).first().click();
    const title = 'RMTv' + version + '更新内容';
    await page.locator('button[data-route="更新日志/' + title + '"]').click();
    await page.locator('[data-route="更新日志/' + title + '"]:not(button)').first().waitFor();
    assert.deepEqual(errors, []);
    console.log(title, '目录跳转通过');
  } finally {
    await browser.close();
  }
}

check(...process.argv.slice(2)).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
