'use strict';
const { contextBridge, ipcRenderer, webUtils } = require('electron');
const listen = channel => callback => { const handler = (_e, data) => callback(data); ipcRenderer.on(channel, handler); return () => ipcRenderer.off(channel, handler); };
const invoke = channel => (...args) => ipcRenderer.invoke(channel, ...args);
contextBridge.exposeInMainWorld('arcus', {
  state: invoke('state'), answer: invoke('answer'), set: invoke('set'), rename: invoke('rename'),
  pickSend: invoke('pick-send'), dropSend: invoke('drop-send'), pickFiles: invoke('pick-files'), describeFiles: invoke('describe-files'), pasteFile: invoke('paste-file'), sendText: invoke('send-text'),
  messages: invoke('messages'), chatOpen: invoke('chat-open'), chatClear: invoke('chat-clear'), deleteDevice: invoke('device-delete'),
  attachment: invoke('attachment'), chooseFolder: invoke('folder'), openFolder: invoke('open-folder'), reveal: invoke('reveal'),
  webEnroll: invoke('web-enroll'), webCode: invoke('web-code'), webRename: invoke('web-rename'), webSite: invoke('web-site'), copy: invoke('copy'),
  updateCheck: invoke('update-check'), updateAction: invoke('update-action'), updateNotes: invoke('update-notes'),
  pathOf: file => webUtils.getPathForFile(file),
  onDevices: listen('devices'), onOffer: listen('offer'), onOfferClosed: listen('offer-closed'), onProgress: listen('progress'),
  onReceived: listen('received'), onIssue: listen('issue'), onChatChanged: listen('chat-changed'), onOpenChat: listen('open-chat'),
  onWebState: listen('web-state'), onToast: listen('toast'), onDelivered: listen('delivered'), onUpdate: listen('update'), onUpdateProgress: listen('update-progress'),
  language: navigator.language
});
