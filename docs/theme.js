// Thème clair / sombre partagé par les pages du site (même mémoire que l'accueil : « cp-theme »).
(function () {
  var root = document.documentElement;
  function get(){ try { return localStorage.getItem('cp-theme') } catch (e) { return null } }
  function put(t){ try { localStorage.setItem('cp-theme', t) } catch (e) {} }
  var sun = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="4.5"/><path d="M12 2v2.5M12 19.5V22M2 12h2.5M19.5 12H22M4.9 4.9l1.8 1.8M17.3 17.3l1.8 1.8M4.9 19.1l1.8-1.8M17.3 6.7l1.8-1.8"/></svg>';
  var moon = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/></svg>';
  root.dataset.theme = get() || (matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark');
  document.addEventListener('DOMContentLoaded', function () {
    var h = document.querySelector('header'); if (!h) return;
    var b = document.createElement('button'); b.className = 'theme-btn'; b.setAttribute('aria-label', root.lang === 'en' ? 'Toggle light / dark mode' : 'Basculer clair / sombre');
    function paint(){ b.innerHTML = root.dataset.theme === 'light' ? moon : sun }
    b.onclick = function () { root.dataset.theme = root.dataset.theme === 'light' ? 'dark' : 'light'; put(root.dataset.theme); paint() };
    paint(); h.appendChild(b);
  });
})();
