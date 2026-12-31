import { test, expect, chromium, type Browser } from '@playwright/test';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const locales = ['en','ja','zh-Hans','ko','es','fr','de','pt-BR'];
const pageName = (lang: string) => (lang === 'en' ? 'index' : lang.split('-')[0]) + '.html';
const urlFor = (lang: string) => pathToFileURL(resolve(process.env.FATHERTONGUE_SITE ?? '../docs', pageName(lang))).href;
const sizes = [320, 390, 580, 768, 900, 920, 1024, 1440];
let browser: Browser;
test.beforeAll(async () => {
  browser = await chromium.launch({ executablePath: process.env.FATHERTONGUE_CHROME, headless: true });
});
test.afterAll(async () => { await browser?.close(); });

for (const [index, lang] of locales.entries()) {
  const url = urlFor(lang);
  const next = locales[(index + 1) % locales.length]!;
  test('site: screenshots only, links, keyboard and zoom · ' + lang, async () => {
    const page = await browser.newPage({ reducedMotion: 'reduce', viewport: { width: 1440, height: 1024 } });
    const errors: string[] = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.route(/^https?:/, route => {
      errors.push(route.request().url());
      return route.abort();
    });
    await page.addInitScript(() => {
      for (const [object, key] of [[window, 'speechSynthesis'], [navigator, 'mediaDevices'], [navigator, 'clipboard']] as const) {
        Object.defineProperty(object, key, { get: () => { throw new Error('unexpected API: ' + key); } });
      }
    });
    await page.goto(url);
    await expect(page.locator('html')).toHaveAttribute('lang', lang);
    await expect(page.locator('link[rel=alternate]')).toHaveCount(locales.length + 1);
    await expect(page.locator('.brand img[src="assets/mark.png"]')).toHaveCount(2);
    await expect(page.locator('link[rel=icon]')).toHaveCount(2);
    await expect(page.locator('input,textarea,select,[contenteditable],[role=textbox],audio,video,iframe,#play')).toHaveCount(0);
    await expect(page.locator('#sample .shot :not(img)')).toHaveCount(0);
    await expect(page.locator('#sample .screen-label')).toBeVisible();
    await expect(page.locator('#demo-text')).toBeVisible();
    await expect(page.locator('a[data-package=mac]')).toHaveCount(3);
    await expect(page.locator('a[data-package=extension]')).toHaveCount(1);
    await expect(page.locator('#sample + #how')).toHaveCount(1);
    await expect(page.locator('#local, .dialogue, .watch-source')).toHaveCount(0);
    await page.locator('#demo-text-tab').press('ArrowRight');
    await expect(page.locator('#demo-audio-tab')).toBeFocused();
    await page.keyboard.press('End');
    await expect(page.locator('#demo-voice-tab')).toBeFocused();
    await page.keyboard.press('ArrowRight');
    await expect(page.locator('#demo-text-tab')).toBeFocused();
    for (const [key, asset] of [['text','text'],['audio','audio'],['voice','dictation']] as const) {
      await page.locator('#demo-' + key + '-tab').click();
      const active = page.getByRole('tabpanel');
      await expect(active).toHaveCount(1);
      await expect(active).toHaveAttribute('id', 'demo-' + key);
      const img = active.locator('img').first();
      await expect(img).toHaveAttribute('src', 'assets/' + lang.split('-')[0] + '/' + asset + '.png');
      await expect(img).toHaveAttribute('alt', /\S+/);
      await active.locator('img').evaluateAll(images => Promise.all(images.map(image => (image as HTMLImageElement).decode())));
      await active.locator('.shot').click();
      await expect(page.locator('dialog')).toBeHidden();
      await page.locator('#zoom').click();
      await expect(page.locator('dialog')).toBeVisible();
      await expect(page.locator('dialog img')).toHaveCount(key === 'voice' ? 2 : 1);
      if (key === 'text') await page.locator('#close').click();
      else await page.keyboard.press('Escape');
      await expect(page.locator('dialog')).toBeHidden();
      await expect(page.locator('#zoom')).toBeFocused();
    }
    await page.locator('#demo-voice .go-how').click();
    await expect(page.locator('#guide-voice')).toBeInViewport();
    const llm = page.locator('.intro .on-device a[href="#models"]');
    await expect(llm).toContainText('LLM');
    await expect(page.locator('.intro .on-device')).toHaveCSS('font-weight', '400');
    await expect(llm).toHaveCSS('font-weight', '400');
    await expect(page.locator('.intro')).not.toContainText('ChatGPT');
    await llm.click();
    await expect(page.locator('#models h2')).toBeInViewport();
    await page.locator('#guide-text a[href="#setup-openclip"]').click();
    const plugin = page.locator('#setup-openclip');
    const button = plugin.locator('a[data-package=openclip]');
    await expect(button).toBeInViewport();
    await expect(button).toHaveAttribute('download', '');
    await expect(button).toHaveAttribute('href', /\/fathertongue-openclip-\d+\.\d+\.\d+\.zip$/);
    expect(await page.locator('#assets a[data-package=openclip]').getAttribute('href')).toBe(await button.getAttribute('href'));
    await expect(plugin.locator('li')).toHaveCount(3);
    await expect(plugin.locator('code')).toHaveText('fathertongue.openclipext');
    await plugin.locator('.action-icon').evaluate(image => (image as HTMLImageElement).decode());
    await page.locator('#guide-text a[href="#setup-extension"]').click();
    await expect(page.locator('#setup-extension code')).toBeVisible();
    await page.locator('footer a[href="#privacy"]').click();
    await expect(page.locator('#privacy p').first()).toBeInViewport();
    expect(errors).toEqual([]);
    await page.close();
  });

  test('site: menu and language switch keep the selected tab and question · ' + lang, async () => {
    const page = await browser.newPage({ reducedMotion: 'reduce', viewport: { width: 390, height: 844 } });
    await page.goto(url);
    const menu = page.locator('#locale summary');
    await page.locator('#menu').click();
    await expect(page.locator('#links')).toBeVisible();
    await menu.click();
    await expect(page.locator('#links')).toBeHidden();
    await expect(page.locator('#locale [aria-current=page]')).toHaveAttribute('lang', lang);
    expect(await page.locator('#locale a').evaluateAll(links => links.map(link => [link.getAttribute('lang'),link.getAttribute('href')]))).toEqual(locales.map(l => [l, pageName(l)]));
    await page.keyboard.press('Escape');
    await expect(menu).toBeFocused();
    await expect(page.locator('.choices')).toBeHidden();
    await menu.click();
    await page.locator('h1').click({ position: { x: 3, y: 4 } });
    await expect(page.locator('.choices')).toBeHidden();
    await page.locator('#demo-voice-tab').click();
    await menu.click();
    const nextLink = page.locator('#locale a[lang="' + next + '"]');
    await expect(nextLink).toHaveAttribute('href', pageName(next) + '#demo-voice-tab');
    await nextLink.click();
    await expect(page.locator('html')).toHaveAttribute('lang', next);
    await expect(page.locator('#demo-voice')).toBeInViewport();
    await expect(page.locator('#demo-voice-tab')).toHaveAttribute('aria-selected', 'true');
    expect(await page.evaluate(() => document.querySelector('.tabs')!.getBoundingClientRect().top >=
      document.querySelector('header')!.getBoundingClientRect().bottom)).toBe(true);
    await page.locator('#zoom').click();
    await expect(page.locator('dialog .hud')).toBeInViewport();
    await page.keyboard.press('Escape');
    await page.goto(urlFor(next) + '#privacy');
    await expect(page.locator('#privacy p').first()).toBeInViewport();
    await menu.click();
    const prevLink = page.locator('#locale a[lang="' + lang + '"]');
    await expect(prevLink).toHaveAttribute('href', pageName(lang) + '#privacy');
    await prevLink.click();
    await expect(page.locator('html')).toHaveAttribute('lang', lang);
    await expect(page.locator('#privacy p').first()).toBeInViewport();
    await page.goto(url + '#local');
    await expect(page.locator('#models h2')).toBeInViewport();
    await page.goto(url + '#browser');
    await expect(page.locator('#setup-extension code')).toBeVisible();
    await page.goto(url + '#setup-openclip');
    await expect(page.locator('#setup-openclip a[download]')).toBeInViewport();
    await page.goto(url + '#first-open');
    await expect(page.locator('#first-open p').first()).toBeVisible();
    await page.close();
  });

  test('site: responsive navigation and script-free fallback · ' + lang, async () => {
    const page = await browser.newPage({ reducedMotion: 'reduce' });
    await page.goto(url);
    await page.locator('#setup-openclip summary').click();
    for (const width of sizes) {
      await page.setViewportSize({ width, height: 844 });
      await page.locator('#locale summary').click();
      await expect(page.locator('.choices')).toBeInViewport({ ratio: 0.99 });
      await page.keyboard.press('Escape');
      const problems = await page.evaluate(() => {
        const items = [...document.querySelectorAll('header .brand,#locale summary,.tabs button,#zoom,.screen-label,header nav a')];
        const rects = items.map(el => el.getBoundingClientRect()).filter(rect => rect.width > 0);
        const overlap = rects.some((r,i) => rects.slice(i + 1).some(s =>
          r.left < s.right && s.left < r.right && r.top < s.bottom && s.top < r.bottom));
        return { overflow: document.documentElement.scrollWidth - innerWidth, overlap };
      });
      expect(problems, lang + ' at ' + width).toEqual({overflow:0, overlap:false});
    }
    await page.close();
    const simple = await browser.newPage({ javaScriptEnabled: false, viewport: {width:320,height:704} });
    await simple.goto(url);
    for (const id of ['links','setup-mac','demo-text','demo-audio','demo-voice','locale']) {
      await expect(simple.locator('#' + id)).toBeVisible();
    }
    await expect(simple.locator('#zoom')).toBeHidden();
    await simple.locator('#setup-openclip summary').click();
    await expect(simple.locator('#setup-openclip a[download]')).toBeVisible();
    await simple.locator('#locale summary').click();
    await expect(simple.locator('.choices a')).toHaveCount(locales.length);
    expect(await simple.evaluate(() => document.documentElement.scrollWidth)).toBe(320);
    await simple.close();
  });
}
