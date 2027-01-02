function messageForDevice(token,payload,platform){
 // Existing Home Screen installations may still run the original worker, which
 // accepts only these two envelope types. Keep the real event type separately.
 const data=['schedule_notification','schedule_announcement','hr_reminder','position_reminder','denied_review','attendance_notice','seat_request'].includes(payload.type)
  ? {...payload,eventType:payload.type,type:'approval_required'}
  : {...payload};
 const message={token,data,webpush:{headers:{TTL:'86400',Urgency:'high'}}};
 // The iPhone app has no service worker: iOS itself shows the alert, so the
 // title and body travel in the APNs payload. data still carries the click target.
 if(platform==='ios-app')message.apns={
  headers:{'apns-priority':'10','apns-push-type':'alert','apns-expiration':String(Math.floor(Date.now()/1000)+86400)},
  payload:{aps:{alert:{title:String(payload.title||'MUFC'),body:String(payload.body||'')},sound:'default',
   'thread-id':String(payload.eventType||payload.type||'mufc')}}
 };
 return message;
}
module.exports={messageForDevice};
