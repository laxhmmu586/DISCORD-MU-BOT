'use strict';
// LBS folded sidebar: the signed-in person's profile photo, centred over the icons below it.
// Without a photo the LAKE badge stays. The same edits are already in public/public/cbs.html
// and mobile/pages/cbs.html.
module.exports = [
  [
`    body.sidebar-collapsed .brand { overflow:hidden; width:38px; padding:0; font-size:0; text-align:center; }
`,
`    body.sidebar-collapsed .brand { overflow:hidden; flex:none; align-self:center; width:38px; padding:0; font-size:0; text-align:center; }
    .brand img { display:none; }
    @media (min-width:841px) {
      body.sidebar-collapsed .brand img { display:block; width:38px; height:38px; border-radius:999px; object-fit:cover; }
      body.sidebar-collapsed .brand.has-photo::after { display:none!important; }
    }
`],
  [
`    document.querySelectorAll('[data-baggage-chart-image]').forEach(`,
`    async function showSidebarPhoto(user) {
      const brand = document.querySelector('.brand');
      brand.classList.remove('has-photo');
      brand.querySelector('img')?.remove();
      const email = user?.email;
      if (!email) return;
      try {
        const response = await fetch(\`\${apiBase}/cbs-avatars?who=\${encodeURIComponent(email)}\`, { cache:'no-store' });
        const photo = response.ok ? (await response.json()).avatars?.[email] : '';
        if (!/^data:image\\/(png|jpeg|webp);base64,/.test(photo || '') || firebase.auth().currentUser?.email !== email) return;
        const img = document.createElement('img');
        img.alt = '';
        img.onload = () => { brand.replaceChildren(brand.textContent, img); brand.classList.add('has-photo'); };
        img.src = photo;
      } catch {}
    }
    try { window.firebase?.auth?.().onAuthStateChanged(showSidebarPhoto); } catch {}
    document.querySelectorAll('[data-baggage-chart-image]').forEach(`],
];
