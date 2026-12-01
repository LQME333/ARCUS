'use strict';
const { contextBridge, ipcRenderer } = require('electron');
const listen = channel => callback => { const handler = (_e, data) => callback(data); ipcRenderer.on(channel, handler); return () => ipcRenderer.off(channel, handler); };
contextBridge.exposeInMainWorld('arcus', {
  state: () => ipcRenderer.invoke('state'),
  answer: (id, yes) => ipcRenderer.invoke('answer', id, yes),
  send: peerId => ipcRenderer.invoke('send', peerId),
  rename: name => ipcRenderer.invoke('rename', name),
  autoSave: on => ipcRenderer.invoke('autosave', on),
  chooseFolder: () => ipcRenderer.invoke('folder'),
  openFolder: () => ipcRenderer.invoke('open-folder'),
  reveal: file => ipcRenderer.invoke('reveal', file),
  remote: () => ipcRenderer.invoke('remote'),
  onPeers: listen('peers'), onOffer: listen('offer'), onOfferClosed: listen('offer-closed'),
  onProgress: listen('progress'), onReceived: listen('received'), onIssue: listen('issue'),
  language: navigator.language
});
