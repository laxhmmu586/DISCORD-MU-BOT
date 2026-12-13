(() => {
  const button = document.querySelector('.menu-toggle');
  const scrim = document.querySelector('.sidebar-scrim');
  const sidebar = document.getElementById('home-sidebar');
  const collapse = document.querySelector('.sidebar-collapse');
  function setCollapsed(collapsed) {
    document.body.classList.toggle('sidebar-collapsed', collapsed);
    collapse.setAttribute('aria-expanded', String(!collapsed));
    collapse.setAttribute('aria-label', collapsed ? 'Expand sidebar' : 'Collapse sidebar');
    collapse.title = collapsed ? 'Expand sidebar' : 'Collapse sidebar';
    try { localStorage.setItem('has-home-sidebar-collapsed', String(collapsed)); } catch {}
  }
  let savedCollapsed = false;
  try { savedCollapsed = localStorage.getItem('has-home-sidebar-collapsed') === 'true'; } catch {}
  setCollapsed(savedCollapsed);
  collapse.addEventListener('click', () => setCollapsed(!document.body.classList.contains('sidebar-collapsed')));
  function positionCollapse() {
    if (matchMedia('(max-width:760px)').matches) return;
    const overview = document.querySelector('.home-overview').getBoundingClientRect();
    const panels = document.querySelector('.home-panels').getBoundingClientRect();
    collapse.style.top = ((overview.bottom + panels.top) / 2 - sidebar.getBoundingClientRect().top - collapse.offsetHeight / 2) + 'px';
  }
  new ResizeObserver(positionCollapse).observe(document.querySelector('.home-overview'));
  window.addEventListener('resize', positionCollapse);
  function labelSidebarLinks() {
    sidebar.querySelectorAll('nav a').forEach(link => {
      const svg = link.querySelector('svg');
      if (svg && (link.hasAttribute('data-schedule-nav') || link.hasAttribute('data-briefing-nav'))) {
        const art = document.createElement('span'); art.className = 'art-icon ' + (link.hasAttribute('data-schedule-nav') ? 'icon-schedule' : 'icon-briefing'); art.setAttribute('aria-hidden', 'true'); svg.replaceWith(art);
      }
      const label = link.querySelector('span:not(.art-icon):not(.request-alert)')?.textContent?.trim() || link.textContent.trim();
      if (label) { link.setAttribute('aria-label', label); link.title = label; }
    });
  }
  new MutationObserver(records => { if (records.some(record => record.type === 'childList')) labelSidebarLinks(); }).observe(sidebar, {childList: true, subtree: true}); labelSidebarLinks();
  function closeMenu() { document.body.classList.remove('sidebar-open'); button.setAttribute('aria-expanded', 'false'); scrim.hidden = true; }
  button.addEventListener('click', () => {
    const open = !document.body.classList.contains('sidebar-open');
    document.body.classList.toggle('sidebar-open', open); button.setAttribute('aria-expanded', String(open)); scrim.hidden = !open;
  });
  scrim.addEventListener('click', closeMenu);
  document.addEventListener('keydown', event => { if (event.key === 'Escape') closeMenu(); });
  document.getElementById('home-sidebar').addEventListener('click', event => { if (event.target.closest('a')) closeMenu(); });
  const format = new Intl.DateTimeFormat('en-US', {timeZone: 'America/Los_Angeles', weekday: 'short', month: 'short', day: 'numeric'});
  const updateDate = () => { document.getElementById('home-date').textContent = format.format(new Date()); };
  updateDate(); setInterval(updateDate, 60000);
  const header = document.querySelector('.home-topbar');
  const departmentMenus = [...document.querySelectorAll('.department-nav')];
  departmentMenus.forEach(menu => {
    menu.addEventListener('toggle', () => { if (menu.open) departmentMenus.forEach(other => { if (other !== menu) other.open = false; }); });
  });
  document.addEventListener('click', event => { departmentMenus.forEach(menu => { if (!menu.contains(event.target)) menu.open = false; }); });
  document.addEventListener('keydown', event => { if (event.key === 'Escape') departmentMenus.forEach(menu => { if (menu.open) { menu.open = false; menu.querySelector('summary').focus(); } }); });
  const moveFeatures = () => { const features = header.querySelector('.workspace-features'); if (features) document.querySelector('.sidebar-footer').before(features); };
  new MutationObserver(moveFeatures).observe(header, {childList: true}); moveFeatures();
  if (window.firebase?.apps?.length && typeof firebase.auth === 'function') {
    const accountScript = document.createElement('script'); accountScript.src = '/flight-account.js?v=20261122-top-navigation';
    const inboxScript = document.createElement('script'); inboxScript.src = '/request-inbox.js?v=20261031-report-time';
    accountScript.async = false; inboxScript.async = false;
    accountScript.onload = () => { const accessScript = document.createElement('script'); accessScript.src = '/has-report-access.js?v=20261030-glass-clean-routes'; document.head.append(accessScript); };
    document.head.append(accountScript, inboxScript);
  } else {
    const login = document.createElement('a'); login.href = '/login.html'; login.className = 'home-sign-in'; login.textContent = 'Sign in'; document.getElementById('flight-account').append(login);
  }
  window.addEventListener('workspace-profile', ({detail: {profile, user}}) => {
    const eligible = Boolean(user && profile && (profile.canViewOperations ?? (profile.station === 'LAX' && profile.account === 'MU')));
    const excluded = ![profile?.loginId, profile?.email, profile?.companyEmail, user?.email].some(v => String(v || '').toLowerCase() === 'test@hm.com') && [profile?.name, profile?.nickname].some(v => ['DEMOHAS', 'HASOPSRAMP'].includes(String(v || '').toUpperCase().replace(/[^A-Z0-9]/g, '')));
    document.querySelectorAll('[data-home-operations]').forEach(link => { link.hidden = !eligible || excluded; });
    // The shared account menu converts the Profile sidebar entry to the scoped Briefing entry.
    const briefing = document.querySelector('.home-sidebar [data-briefing-nav]');
    if (briefing) briefing.querySelector('svg')?.classList.add('briefing-icon');
  });
  if (new URLSearchParams(location.search).get('preview') === '1') {
    document.querySelectorAll('a[href="/home"],a[href="/admin"],a[href="/has-checklist"],a[href="/info"]').forEach(link => link.href += '?preview=1');
  }
})();
