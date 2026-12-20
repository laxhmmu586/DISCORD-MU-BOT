/* Briefing in the MUFC app's look (same rules the iOS app injects), in every browser:
   - phone width: the page itself takes the app look; the top menu row folds into the side
     menu (the menu button, or a swipe right on the left half, opens it);
   - wider screens: the website header and side menu stay, and the Briefing shows in a
     phone-width column in the app look (the same page, framed with ?embed=1).
   Inactive inside the iOS app, which brings its own copy. */
(function () {
  if (document.getElementById('mufc-app-style')) return;
  var query = new URLSearchParams(location.search);
  if (query.get('embed') === '1') {
    /* The framed copy: no website header or side menu (the page around it has them);
       links open in the whole window. */
    document.documentElement.classList.add('mufc-briefing-embed');
    document.addEventListener('click', function (e) {
      var a = e.target && e.target.closest && e.target.closest('a[href]');
      if (!a || a.target || a.hasAttribute('download') || e.defaultPrevented) return;
      var url = new URL(a.href, location.href);
      if (url.origin !== location.origin || url.pathname === location.pathname) return;
      e.preventDefault();
      window.top.location.href = url.href;
    });
    return;
  }
  if (window.self !== window.top || query.get('quick')) return;
  if (window.matchMedia('(max-width: 820px)').matches) return;
  document.documentElement.classList.add('mufc-briefing-frame');
  var mount = function () {
    var main = document.querySelector('main.briefing-shell');
    if (!main || main.querySelector('.mufc-briefing-frame-wrap')) return;
    var q = new URLSearchParams(location.search);
    q.set('embed', '1');
    var wrap = document.createElement('div');
    wrap.className = 'mufc-briefing-frame-wrap';
    var frame = document.createElement('iframe');
    frame.title = 'Briefing';
    frame.src = location.pathname + '?' + q.toString() + location.hash;
    wrap.appendChild(frame);
    main.appendChild(wrap);
  };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', mount); else mount();
})();
(function () {
  if (document.getElementById('mufc-app-style')) return;
  var narrow = window.matchMedia('(max-width: 820px)');
  if (narrow.addEventListener) narrow.addEventListener('change', function () { location.reload(); });
  if (!narrow.matches) return;
  document.documentElement.classList.add('mufc-briefing', 'mufc-briefing-web');
  var briefing = true;
  var ready = function (fn) { if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', fn); else fn(); };
      var roster = function () {
        var el = document.querySelector('.briefing-roster');
        if (el && !el.classList.contains('mufc-roster')) {
          el.classList.add('mufc-roster');
          document.body.appendChild(el);
          var scrim = document.createElement('div');
          scrim.className = 'mufc-roster-scrim';
          scrim.addEventListener('click', function () { document.documentElement.classList.remove('mufc-roster-open'); });
          document.body.appendChild(scrim);
        }
        return el;
      };
      var toggle = null;
      var rosterOpen = function (open) {
        var el = roster();
        if (open && !el) return false;
        document.documentElement.classList.toggle('mufc-roster-open', open);
        if (toggle) {
          toggle.textContent = open ? '\u2039' : '\u203a';
          toggle.setAttribute('aria-expanded', String(open));
          toggle.style.left = open && el ? Math.round(el.getBoundingClientRect().width) + 'px' : '0';
        }
        return true;
      };
      if (briefing) (function addToggle() {
        if (!document.body || !document.querySelector('.briefing-roster')) { setTimeout(addToggle, 300); return; }
        toggle = document.createElement('button');
        toggle.type = 'button';
        toggle.className = 'mufc-roster-toggle';
        toggle.setAttribute('aria-label', "Today's Team");
        toggle.textContent = '\u203a';
        toggle.addEventListener('click', function () {
          rosterOpen(!document.documentElement.classList.contains('mufc-roster-open'));
        });
        document.body.appendChild(toggle);
      })();
      if (briefing) (function () {
        var hold = 0, drag = null, ghost = null, dt = null, over = null, sx = 0, sy = 0;
        function target(x, y) {
          var el = document.elementFromPoint(x, y);
          for (var n = el; n && n.nodeType === 1; n = n.parentElement) if (n.ondrop) return n;
          return null;
        }
        function fire(el, type, x, y) {
          var ev;
          try { ev = new DragEvent(type, { bubbles: true, cancelable: true, clientX: x, clientY: y, dataTransfer: dt }); }
          catch (e) { return; }
          el.dispatchEvent(ev);
        }
        function end() { clearTimeout(hold); hold = 0; if (ghost) ghost.remove(); ghost = null; if (over) over.classList.remove('drag-over'); over = null; drag = null; }
        document.addEventListener('touchstart', function (e) {
          var el = e.target && e.target.closest && e.target.closest('[draggable="true"]');
          if (!el || e.touches.length !== 1 || typeof DataTransfer === 'undefined') return;
          sx = e.touches[0].clientX; sy = e.touches[0].clientY;
          hold = setTimeout(function () {
            hold = 0; dt = new DataTransfer(); drag = el;
            fire(el, 'dragstart', sx, sy);
            ghost = document.createElement('div'); ghost.className = 'mufc-drag-ghost';
            ghost.textContent = (el.textContent || '').replace(/[×✕]/g, '').trim();
            ghost.style.left = sx + 'px'; ghost.style.top = sy + 'px'; document.body.appendChild(ghost);
            if (navigator.vibrate) navigator.vibrate(10);
          }, 280);
        }, { passive: true });
        document.addEventListener('touchmove', function (e) {
          var t = e.touches[0];
          if (hold && (Math.abs(t.clientX - sx) > 8 || Math.abs(t.clientY - sy) > 8)) { clearTimeout(hold); hold = 0; }
          if (!drag) return;
          e.preventDefault();
          ghost.style.left = t.clientX + 'px'; ghost.style.top = t.clientY + 'px';
          var next = target(t.clientX, t.clientY);
          if (next !== over) { if (over) { over.classList.remove('drag-over'); fire(over, 'dragleave', t.clientX, t.clientY); } over = next; }
          if (over) fire(over, 'dragover', t.clientX, t.clientY);
        }, { passive: false });
        document.addEventListener('touchend', function (e) {
          if (!drag) { clearTimeout(hold); hold = 0; return; }
          var t = e.changedTouches[0], drop = target(t.clientX, t.clientY);
          if (drop) fire(drop, 'drop', t.clientX, t.clientY);
          fire(drag, 'dragend', t.clientX, t.clientY);
          end();
        });
        document.addEventListener('touchcancel', end);
      })();
  ready(function () {
{
    var names = { 'Contact Information': 'Contact Info', 'On Duty / Supervisor / Lead': 'On Duty' };
    var rename = function () {
      document.querySelectorAll('.briefing-reference-rail [data-reference]').forEach(function (b) {
        var t = b.textContent.trim(); if (names[t]) b.textContent = names[t];
      });
      var lab = document.querySelector('label[for=briefing-duty-counterSupervisor]');
      if (lab) lab.childNodes.forEach(function (n) {
        if (n.nodeType === 3 && n.textContent.trim() === 'On Duty / Supervisor / Lead') n.textContent = 'On Duty';
      });
    };
    ready(rename);
    new MutationObserver(function () { clearTimeout(rename.t); rename.t = setTimeout(rename, 80); })
      .observe(document.documentElement, { childList: true, subtree: true });
  }
  });
})();
(function () {
  if (document.getElementById('mufc-app-style') || !document.documentElement.classList.contains('mufc-briefing-web')) return;
  var shortText = function (t) {
    t = (t || '').trim();
    if (/^all changes saved/i.test(t) || /^saved/i.test(t)) return ['Saved.', 'ok'];
    if (/^saving/i.test(t)) return ['Saving…', 'busy'];
    if (/^not saved|error|failed|could not/i.test(t)) return ['Not saved', 'error'];
    if (/cleared/i.test(t)) return ['Cleared', 'ok'];
    return [t.length > 12 ? t.slice(0, 11) + '…' : t, 'info'];
  };
  function paint(st) {
    var s = shortText(st.textContent);
    if (st.getAttribute('data-short') !== s[0]) st.setAttribute('data-short', s[0]);
    if (st.getAttribute('data-state') !== s[1]) st.setAttribute('data-state', s[1]);
  }
  function arrange() {
    var actions = document.querySelector('.briefing-actions'), st = document.getElementById('briefing-status');
    if (actions && st && st.parentElement !== actions) {
      actions.appendChild(st);
      new MutationObserver(function () { paint(st); }).observe(st, { childList: true, characterData: true, subtree: true });
    }
    if (st) paint(st);
    var rail = document.querySelector('.briefing-reference-rail'), bar = document.querySelector('.briefing-datebar');
    if (rail && bar && !rail.classList.contains('mufc-ref-row')) { rail.classList.add('mufc-ref-row'); bar.after(rail); }
  }
  var go = function () { arrange(); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', go); else go();
  new MutationObserver(function () { clearTimeout(go.t); go.t = setTimeout(go, 60); }).observe(document.documentElement, { childList: true, subtree: true });
})();

/* Phone browsers: the top menu row is folded away (CSS); a swipe right on the left half opens
   the side menu, a swipe left closes it, as in the app. */
(function () {
  if (document.getElementById('mufc-app-style') || !document.documentElement.classList.contains('mufc-briefing-web')) return;
  if (document.documentElement.classList.contains('mufc-briefing-embed')) return;
  var x0 = 0, y0 = 0, edge = false, active = false;
  function blocked(node) {
    for (var n = node; n && n.nodeType === 1; n = n.parentElement) {
      if (/^(INPUT|TEXTAREA|SELECT|CANVAS)$/.test(n.tagName) || n.isContentEditable) return true;
      if (n.scrollWidth > n.clientWidth + 2 && n.scrollLeft > 0) {
        var o = getComputedStyle(n).overflowX;
        if (o === 'auto' || o === 'scroll') return true;
      }
    }
    return false;
  }
  document.addEventListener('touchstart', function (e) {
    if (e.touches.length !== 1) { active = false; return; }
    x0 = e.touches[0].clientX; y0 = e.touches[0].clientY;
    edge = x0 < innerWidth * 0.5 && !blocked(e.target) && !(e.target.closest && e.target.closest('[draggable="true"]'))
      && !document.documentElement.classList.contains('mufc-roster-open');
    active = edge || document.body.classList.contains('sidebar-open');
  }, { passive: true });
  document.addEventListener('touchend', function (e) {
    if (!active) return; active = false;
    var t = e.changedTouches[0], dx = t.clientX - x0, dy = t.clientY - y0;
    if (Math.abs(dy) > 60 || Math.abs(dx) < 70 || Math.abs(dx) < Math.abs(dy) * 2) return;
    var menu = document.querySelector('.menu-toggle'), open = document.body.classList.contains('sidebar-open');
    if (dx > 0 && edge && !open) { if (menu) menu.click(); }
    else if (dx < 0 && open) { var scrim = document.querySelector('.sidebar-scrim'); if (scrim) scrim.click(); else if (menu) menu.click(); }
  }, { passive: true });
})();
