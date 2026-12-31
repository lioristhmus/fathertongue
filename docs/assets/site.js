/* Local navigation and screenshot viewing only. */
(() => {
  'use strict';
  const byId = id => document.getElementById(id);
  const menu = byId('menu');
  const links = byId('links');
  const locale = byId('locale');
  const gallery = byId('sample');
  const tabs = Array.from(gallery.querySelectorAll('[role=tab]'));
  const selected = () => gallery.querySelector('[aria-selected=true]');
  const panel = tab => byId(tab.getAttribute('aria-controls'));
  const bar = () => document.querySelector('header').offsetHeight;

  function showMenu(open) {
    links.classList.toggle('open', open);
    menu.setAttribute('aria-expanded', String(open));
    if (open) locale.open = false;
  }
  menu.addEventListener('click', () => showMenu(!links.classList.contains('open')));
  function dismiss(event) {
    if (!locale.contains(event.target)) locale.open = false;
    if (!menu.contains(event.target) && (!links.contains(event.target) || event.type === 'click')) showMenu(false);
  }
  document.addEventListener('click', dismiss);
  document.addEventListener('focusin', dismiss);
  document.addEventListener('keydown', event => {
    if (event.key !== 'Escape') return;
    if (locale.open) {
      locale.open = false;
      locale.querySelector('summary').focus();
    } else if (links.classList.contains('open')) {
      showMenu(false);
      menu.focus();
    }
  });

  function activate(chosen) {
    for (const tab of tabs) {
      const active = tab === chosen;
      tab.setAttribute('aria-selected', String(active));
      tab.tabIndex = active ? 0 : -1;
      panel(tab).hidden = !active;
    }
  }
  tabs.forEach((tab, i) => {
    tab.addEventListener('click', () => {
      activate(tab);
      tab.focus({preventScroll: true});
    });
    tab.addEventListener('keydown', event => {
      const next = {ArrowRight: i+1, ArrowLeft: i-1, Home: 0, End: tabs.length-1}[event.key];
      if (!Number.isInteger(next)) return;
      event.preventDefault();
      tabs[(next + tabs.length) % tabs.length].click();
    });
  });

  // Older shared URLs still point to the right section.
  const aliases = new Map([
    ['features','how'], ['local','models'], ['start','setup'], ['browser','setup-extension'], ['keys','guide-voice'],
    ['view-text','guide-text'], ['view-dictation','guide-voice'], ['view-snippets','dictionary'],
    ['view-extension','setup-extension'], ['view-notes','video']
  ]);
  function revealHash() {
    const id = location.hash.slice(1);
    const target = byId(aliases.get(id) || id);
    if (!target) return;
    if (target.matches('[role=tabpanel],[role=tab]')) {
      activate(target.matches('[role=tab]') ? target : byId(target.getAttribute('aria-labelledby')));
      gallery.scrollIntoView();
    } else if (target.matches('details') || aliases.has(id)) {
      if (target.matches('details')) target.open = true;
      target.scrollIntoView();
    }
  }
  window.addEventListener('hashchange', revealHash);
  document.querySelectorAll('a[href^="#"]').forEach(a => a.addEventListener('click', () => {
    const target = byId(a.hash.slice(1));
    if (target?.matches('details')) target.open = true;
    if (a.classList.contains('go-how')) target?.focus({preventScroll: true});
  }));

  function visibleSection() {
    const top = bar();
    const visible = el => {
      const rect = el.getBoundingClientRect();
      return rect.height > 0 && rect.top < innerHeight && rect.bottom > top;
    };
    // Keep an open question or a linked guide, including at the bottom of the page.
    const id = location.hash.slice(1);
    const anchor = byId(aliases.get(id) || id);
    if (anchor?.matches('.walk,details[open]') && visible(anchor)) return anchor.id;
    const detail = Array.from(document.querySelectorAll('main details[open], #assets[open]')).find(visible);
    if (detail) return detail.id;
    if (scrollY < 4 && selected() === tabs[0]) return '';
    const sections = Array.from(document.querySelectorAll('main section[id]'));
    const part = sections.filter(el => visible(el) && el.getBoundingClientRect().top <= top + innerHeight * .2).at(-1);
    if (part && part !== gallery) return part.id;
    // A fragment on the image itself would scroll the tab strip under the sticky header.
    if (part === gallery || (visible(gallery) && selected() !== tabs[0])) return selected().id;
    return '';
  }
  locale.addEventListener('toggle', () => {
    if (!locale.open) return;
    showMenu(false);
    const hash = visibleSection();
    for (const link of locale.querySelectorAll('a')) {
      const file = link.getAttribute('href').split('#')[0];
      link.setAttribute('href', hash ? file + '#' + hash : file);
    }
  });

  locale.addEventListener('click', event => {
    if (event.target.closest('a')) locale.open = false;
  });

  const viewer = byId('viewer');
  const scroll = viewer.querySelector('.scroll');
  byId('zoom').addEventListener('click', () => {
    const shot = panel(selected()).querySelector('.shot').cloneNode(true);
    for (const img of shot.querySelectorAll('img')) img.loading = 'eager';
    scroll.replaceChildren(shot);
    viewer.showModal();
    scroll.scrollTop = 0;
    const hud = shot.querySelector('.hud');
    const center = hud ? hud.offsetLeft : scroll.scrollWidth / 2;
    scroll.scrollLeft = center - scroll.clientWidth / 2;
  });
  byId('close').addEventListener('click', () => viewer.close());
  viewer.addEventListener('click', event => { if (event.target === viewer) viewer.close(); });
  viewer.addEventListener('close', () => scroll.replaceChildren());
  revealHash();
})();
