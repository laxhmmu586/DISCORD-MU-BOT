/* Phone Schedule: the top menu row is folded away (schedule-glass.css). A swipe right on the left
   half opens the side menu, a swipe left closes it, as on Briefing. The iOS app has its own copy. */
(function () {
  if (document.getElementById('mufc-app-style') || !matchMedia('(max-width:600px)').matches) return;
  var x0 = 0, y0 = 0, edge = false, active = false;
  function blocked(node) {
    for (var n = node; n && n.nodeType === 1; n = n.parentElement) {
      if (/^(INPUT|TEXTAREA|SELECT|DIALOG)$/.test(n.tagName) || n.isContentEditable) return true;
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
    edge = x0 < innerWidth * 0.5 && !blocked(e.target);
    active = edge || document.body.classList.contains('sidebar-open');
  }, { passive: true });
  document.addEventListener('touchend', function (e) {
    if (!active) return; active = false;
    var t = e.changedTouches[0], dx = t.clientX - x0, dy = t.clientY - y0;
    if (Math.abs(dy) > 60 || Math.abs(dx) < 70 || Math.abs(dx) < Math.abs(dy) * 2) return;
    var menu = document.querySelector('.menu-toggle'), open = document.body.classList.contains('sidebar-open');
    if (menu && (dx > 0 && edge && !open || dx < 0 && open)) menu.click();
  }, { passive: true });
})();
