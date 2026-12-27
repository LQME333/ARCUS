'use strict';
// The QR code of Arcus Web is …/link#<link>. A phone with Arcus opens the app instead of this page; it only shows when
// the phone does not do that by itself, or has no Arcus (or one before 1.0.7). What follows # is never sent to the server.
const $=s=>document.querySelector(s), ua=navigator.userAgent;
const link=/^#([\w-]{22})$/.exec(location.hash)?.[1];
// HarmonyOS 4 and earlier are Android and say so.
const android=/Android/.test(ua), inApp=/MicroMessenger|\bQQ\/|Weibo|DingTalk|Lark|AlipayClient/i.test(ua);
$('#text').dataset.t=!link?'link_bad':!android?'link_other':inApp?'link_in_app':'link_text';
$('#need').hidden=!android;
if(link&&android&&!inApp){
  // Names the app, so no other one can take the link; without Arcus (or with an old one) the browser opens the downloads.
  $('#open').href=`intent://${location.host}/link#${link}#Intent;scheme=https;package=app.arcus.transfer;S.browser_fallback_url=${encodeURIComponent('https://arcus-site.arcus-lqme.workers.dev')};end`;
  $('#openLine').hidden=false;
}
translate();
