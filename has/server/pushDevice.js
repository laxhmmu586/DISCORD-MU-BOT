'use strict';
// iPad Home Screen apps may identify as desktop Safari. Their registration
// carries ios-pwa; legacy phone registrations retain a mobile user agent.
// ios-app is the MUFC iPhone app (native push through FCM/APNs).
function isMobileDevice(device) {
  return ['ios-pwa','android-web','ios-app'].includes(device.platform) || /Android|iPhone|iPad|iPod|Windows Phone/i.test(device.user_agent || device.userAgent || '');
}
module.exports={isMobileDevice};
