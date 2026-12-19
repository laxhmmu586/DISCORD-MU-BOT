/*
 * MUFC iOS app bridge. Does nothing in a normal browser.
 * Inside the MUFC iOS app (Capacitor) it:
 *  - hides Google sign-in (Google blocks sign-in inside embedded web views),
 *  - offers Face ID login: email + password are kept in the iOS Keychain and
 *    only read back after Face ID / passcode succeeds,
 *  - opens links to other sites in the in-app Safari sheet.
 */
(function () {
  'use strict';
  var cap = window.Capacitor;
  if (!cap || typeof cap.isNativePlatform !== 'function' || !cap.isNativePlatform()) return;
  // Newer app builds handle Face ID login and hide Google sign-in natively.
  if (window.__mufcNativeLogin) return;

  var plugins = cap.Plugins || {};
  var Bio = plugins.NativeBiometric;
  var Browser = plugins.Browser;
  var SERVER = 'www.mufcapp.net';
  var OPT_OUT_KEY = 'mufc_native_faceid_declined';

  document.documentElement.classList.add('mufc-native');
  var style = document.createElement('style');
  style.textContent = '.mufc-native #google-login{display:none!important}' +
    '.mufc-faceid-button{display:flex;align-items:center;justify-content:center;gap:10px;margin-top:12px}' +
    '.mufc-faceid-button svg{width:22px;height:22px}';
  document.head.appendChild(style);

  function biometryName(type) {
    // BiometryType enum of the plugin: 1 Touch ID, 2 Face ID
    return type === 1 ? 'Touch ID' : 'Face ID';
  }

  async function availability() {
    if (!Bio) return { ok: false };
    try {
      // Face ID / Touch ID itself must be enrolled: the Keychain item is
      // locked to biometrics, so a passcode alone cannot unlock it.
      var r = await Bio.isAvailable({ useFallback: false });
      return { ok: !!r.isAvailable && (r.biometryType === 1 || r.biometryType === 2), name: biometryName(r.biometryType) };
    } catch (e) {
      return { ok: false };
    }
  }

  async function hasSaved() {
    try {
      var c = await Bio.isCredentialsSaved({ server: SERVER });
      return !!(c && c.isSaved);
    } catch (e) {
      return false;
    }
  }

  var api = {
    isNative: true,

    // Called by login.html after a successful email/password sign-in,
    // before it leaves the page.
    afterPasswordLogin: async function (email, password) {
      try {
        var a = await availability();
        if (!a.ok || !email || !password) return;
        var saved = await hasSaved();
        if (!saved && localStorage.getItem(OPT_OUT_KEY) === email) return;
        if (!saved && !window.confirm('启用 ' + a.name + ' 登录？下次可直接用 ' + a.name + ' 登录。\nEnable ' + a.name + ' login for next time?')) {
          localStorage.setItem(OPT_OUT_KEY, email);
          return;
        }
        // BIOMETRY_ANY: iOS Keychain only releases the item after Face ID / Touch ID.
        await Bio.setCredentials({ username: email, password: password, server: SERVER, accessControl: 2 });
        localStorage.removeItem(OPT_OUT_KEY);
      } catch (e) {
        // Face ID cancelled or Keychain unavailable: password login still works.
      }
    },

    forgetFaceIdLogin: async function () {
      try { await Bio.deleteCredentials({ server: SERVER }); } catch (e) {}
    }
  };
  window.MUFCNative = api;

  async function setupLoginPage() {
    var form = document.querySelector('#login-form');
    var emailInput = document.querySelector('#email');
    var passwordInput = document.querySelector('#password');
    if (!form || !emailInput || !passwordInput) return;
    var a = await availability();
    if (!a.ok || !(await hasSaved())) return;

    var button = document.createElement('button');
    button.type = 'button';
    button.className = 'login-button mufc-faceid-button';
    button.innerHTML = '<svg viewBox="0 0 24 24" fill="none" aria-hidden="true"><path d="M4 8V6a2 2 0 0 1 2-2h2M16 4h2a2 2 0 0 1 2 2v2M20 16v2a2 2 0 0 1-2 2h-2M8 20H6a2 2 0 0 1-2-2v-2M9 9v1.5M15 9v1.5M12 9v4h-1M9 16c1.7 1.3 4.3 1.3 6 0" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg><span>使用 ' + a.name + ' 登录</span>';
    var submit = form.querySelector('button[type="submit"]');
    if (submit && submit.nextSibling) form.insertBefore(button, submit.nextSibling);
    else form.appendChild(button);

    var running = false;
    async function loginWithBiometrics() {
      if (running) return;
      running = true;
      try {
        // iOS shows the Face ID prompt itself when the protected Keychain item is read.
        var cred = await Bio.getSecureCredentials({ server: SERVER, reason: '登录 MUFC / Sign in to MUFC', title: 'MUFC' });
        if (!cred || !cred.username || !cred.password) return;
        emailInput.value = cred.username;
        passwordInput.value = cred.password;
        if (submit && submit.disabled) {
          // Firebase still connecting: wait for the form to become ready.
          for (var i = 0; i < 50 && submit.disabled; i++) await new Promise(function (r) { setTimeout(r, 100); });
        }
        if (typeof form.requestSubmit === 'function') form.requestSubmit();
        else form.dispatchEvent(new Event('submit', { cancelable: true }));
      } catch (e) {
        // 21 = saved login gone (e.g. Face ID was reset): remove the button.
        if (e && String(e.code) === '21') { button.remove(); api.forgetFaceIdLogin(); }
        // otherwise cancelled: the user can type the password instead
      } finally {
        running = false;
      }
    }
    button.addEventListener('click', loginWithBiometrics);
    // Offer Face ID straight away when the login page opens, unless a still-valid
    // session is about to send the user on to the app anyway.
    try {
      var auth = window.firebase && window.firebase.auth && window.firebase.auth();
      if (auth) {
        var stop = auth.onAuthStateChanged(function (user) {
          stop();
          if (!user) loginWithBiometrics();
        });
        return;
      }
    } catch (e) {}
    setTimeout(loginWithBiometrics, 400);
  }

  // Open other websites in the in-app Safari sheet instead of replacing the app page.
  document.addEventListener('click', function (event) {
    if (!Browser || event.defaultPrevented) return;
    var link = event.target && event.target.closest ? event.target.closest('a[href]') : null;
    if (!link) return;
    var url;
    try { url = new URL(link.href, location.href); } catch (e) { return; }
    if (!/^https?:$/.test(url.protocol) || url.hostname === location.hostname) return;
    event.preventDefault();
    Browser.open({ url: url.href });
  }, true);

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', setupLoginPage);
  else setupLoginPage();
})();
