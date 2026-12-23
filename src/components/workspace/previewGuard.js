// Installed before user scripts in an opaque-origin preview.
(() => {
  window.alert = () => {};
  window.confirm = () => false;
  window.prompt = () => null;
  function follow(event) {
    const link = event.composedPath().find(el => el instanceof Element && el.matches('a[href],area[href]'));
    if (!link) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    const href = link.getAttribute('href').trim();
    const hash = href.indexOf('#');
    let url;
    if (hash !== 0) {
      try { url = new URL(href, document.baseURI); } catch { return; }
    }
    if (hash === 0 || (hash > 0 && document.URL.split('#')[0] === url.href.split('#')[0])) {
      let id = href.slice(hash + 1);
      try { id = decodeURIComponent(id); } catch { /* literal percent in the id */ }
      const anchor = id ? document.getElementById(id) || document.getElementsByName(id)[0] : document.documentElement;
      anchor?.scrollIntoView({behavior: 'smooth', block: 'start'});
    } else if (event.isTrusted && /^https?:$/.test(url.protocol)) {
      window.parent.postMessage({type: 'aexus-preview-open-url', url: url.href}, '*');
    }
  }
  window.addEventListener('click', follow, true);
  window.addEventListener('auxclick', follow, true);
  window.addEventListener('submit', event => event.preventDefault(), true);
})();
