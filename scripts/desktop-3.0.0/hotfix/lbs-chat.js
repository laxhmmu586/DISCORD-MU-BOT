// LBS case page: comments as a chat (own on the right, others on the left) with the pictures of the
// case in between, one input box under it, and + for pictures and the case updates. It is loaded
// before cbs-data.js, so sending a comment or a picture does not open the "Submitting" window, and
// it uses the helpers of cbs.html (label, escapeHtml, apiBase, ...) once the page runs.
window.LbsChat = (() => {
  'use strict';
  // The supplied vector (HAS-Aviation-Chat): two bubbles, a wing cut out of the front one, in the tab's colour.
  const COMMENTS_ICON = '<svg viewBox="0 32 614 438" aria-hidden="true"><path fill="currentColor" fill-rule="evenodd" d="M454 165 H532 C565 165 591 191 591 224 V349 C591 373 578 391 559 402 L605 462 L489 415 H268 C236 415 211 388 211 355 V311 H354 C409 311 454 278 454 219 Z M337 394 C395 380 454 371 488 350 C511 336 532 310 548 309 H570 C553 331 545 354 527 368 C507 383 422 388 337 394 Z"/><path fill="currentColor" fill-rule="evenodd" d="M141 41 H389 C418 41 440 64 440 94 V218 C440 260 410 295 365 295 H122 L8 336 L68 267 V117 C68 75 99 41 141 41 Z M111 272 C174 252 231 243 266 233 C312 220 345 181 372 155 C379 149 388 150 404 150 L362 225 C350 239 334 243 308 247 C251 254 190 263 111 272 Z"/></svg>';
  const MORE_ICON = '<svg class="chat-squares" viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M4.3 2h4.4a2.3 2.3 0 0 1 2.3 2.3v4.4a2.3 2.3 0 0 1-2.3 2.3h-4.4a2.3 2.3 0 0 1-2.3-2.3v-4.4a2.3 2.3 0 0 1 2.3-2.3zM15.3 2h4.4a2.3 2.3 0 0 1 2.3 2.3v4.4a2.3 2.3 0 0 1-2.3 2.3h-4.4a2.3 2.3 0 0 1-2.3-2.3v-4.4a2.3 2.3 0 0 1 2.3-2.3zM4.3 13h4.4a2.3 2.3 0 0 1 2.3 2.3v4.4a2.3 2.3 0 0 1-2.3 2.3h-4.4a2.3 2.3 0 0 1-2.3-2.3v-4.4a2.3 2.3 0 0 1 2.3-2.3zM15.3 13h4.4a2.3 2.3 0 0 1 2.3 2.3v4.4a2.3 2.3 0 0 1-2.3 2.3h-4.4a2.3 2.3 0 0 1-2.3-2.3v-4.4a2.3 2.3 0 0 1 2.3-2.3z"/></svg>';
  const send = window.fetch.bind(window);
  const PHOTO_BYTES = 700 * 1024; // The server takes requests up to 1 MB, and base64 adds a third.
  const chats = new Map();   // key -> the case as last rendered
  const drafts = new Map();  // key -> comments and pictures that are not on the server yet
  const texts = new Map();   // key -> text in the input box, kept when the list is rendered again
  const photos = new Map();  // key -> pictures of the case
  const files = new Map();   // photo id -> promise of an object URL
  const sending = new Set();
  const places = new Map();  // key -> how far someone scrolled up, kept when the list is rendered again
  const runs = new Map();    // key -> number of its last read
  const lists = new Map();   // kind -> the running read of its case list
  let nextDraft = 1, touched = 0, sent = 0, composing = false, cursor = null;

  const svg = (path) => `<svg viewBox="0 0 24 24" aria-hidden="true">${path}</svg>`;
  const ICONS = {
    photo:'<rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="8.5" cy="9.5" r="1.7"/><path d="m4 18 5.5-5 3.5 3 3-2.5 4.5 4"/>',
    globe:'<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 2.6 4 5.6 4 9s-1 6.4-4 9c-3-2.6-4-5.6-4-9s1-6.4 4-9z"/>',
    bag:'<rect x="4" y="8" width="16" height="12" rx="2.5"/><path d="M9 8V5.5A1.5 1.5 0 0 1 10.5 4h3A1.5 1.5 0 0 1 15 5.5V8M9 8v12M15 8v12"/>',
    calendar:'<rect x="4" y="5" width="16" height="15" rx="2.5"/><path d="M4 10h16M8.5 3v4M15.5 3v4"/>',
    arrival:'<path d="M3 20h18M4 11.5l15 4a1.6 1.6 0 0 0 .8-3.1L15.5 11 11 4.5 9 4l1.5 5.6-4-1.1L5 6l-1.5-.4z"/>',
    ready:'<circle cx="12" cy="12" r="9"/><path d="m8 12.5 3 3 5.5-6.5"/>',
    mail:'<rect x="3" y="5" width="18" height="14" rx="2.5"/><path d="m3.5 7.5 8.5 6 8.5-6"/>',
    file:'<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5M9 13h6M9 17h4"/>',
    bolt:'<path d="M13 3 5 13.5h6L10.5 21 19 10.5h-6z"/>',
    box:'<path d="m12 3 8 4.5v9L12 21l-8-4.5v-9z"/><path d="m4 7.5 8 4.5 8-4.5M12 12v9"/>',
    walk:'<circle cx="13" cy="4.5" r="1.8"/><path d="m9 21 2.5-6L9.5 12l1.5-4.5L15 9l1.5 2.5 2.5 1M11.5 15l3 2 1 4M11 7.5 8 9l-1 3.5"/>',
    lost:'<circle cx="12" cy="12" r="9"/><path d="M9.3 9.5a2.8 2.8 0 1 1 4 2.6c-.9.5-1.3 1-1.3 2M12 17v.2"/>',
    flag:'<path d="M5 21V4M5 4.5c5-2.5 8 2.5 14 0v9c-6 2.5-9-2.5-14 0"/>',
    lock:'<rect x="5" y="10.5" width="14" height="10" rx="2.5"/><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5"/>',
    unlock:'<rect x="5" y="10.5" width="14" height="10" rx="2.5"/><path d="M8 10.5V7.5a4 4 0 0 1 7.7-1.5"/>',
    office:'<path d="M5 21V4.5h9V21M14 9.5h5V21M3 21h18M8 8.5h3M8 12.5h3M8 16.5h3"/>',
    swap:'<path d="M4 8h15l-3.5-3.5M20 16H5l3.5 3.5"/>',
    plane:'<path d="M22 2 11 13M22 2l-7 20-4-9-9-4z"/>',
    back:'<path d="m15 5-7 7 7 7"/>',
    close:'<path d="M6 6l12 12M18 6 6 18"/>'
  };
  // Tile per stage of a passenger case and per resolution of an On-hand or Bag Room case.
  const TILES = {
    worldtracer:['globe'], worldtracer_internal:['globe', 'WT Internal'], requested_bags:['bag'], upcoming_rush:['calendar'],
    baggage_transfer_status_eta:['arrival', 'Transfer ETA'], ready_for_pickup:['ready'], email:['mail'], 'record-pnr':['file'], record:['file'],
    rush:['bolt'], 'on-hand-rush':['bolt'], shipping:['box'], shipped:['box'], 'close-for-shipping':['box'],
    airport_pickup:['walk', 'Airport Pickup'], 'airport-pickup':['walk', 'Airport Pickup'], lost:['lost'], final_destination:['flag', 'Final Dest. Report'],
    closed:['lock'], 'case-close':['lock'], reopen:['unlock'], pvg:['office'], 'change-type':['swap'], exchange:['swap']
  };

  function me() {
    try { return updaterDisplayName(firebase.auth().currentUser?.email || ''); } catch { return ''; }
  }
  const isMine = (who) => { const own = me(); return Boolean(own) && updaterDisplayName(who).toLowerCase() === own.toLowerCase(); };
  const millis = (at) => Date.parse(at || '');
  const chatOf = (node) => chats.get(node.closest('[data-chat]')?.dataset.chat);
  const boxes = (key) => [...document.querySelectorAll('[data-chat]')].filter((box) => box.dataset.chat === key);

  // ---- Messages

  function timeLabel(at) {
    const time = formatEventTime(at).time;
    if (time === '--:--') return '';
    return new Date(at).toDateString() === new Date().toDateString() ? time : `${activityDayLabel(at)} ${time}`;
  }
  function messageHtml(item) {
    const mine = Boolean(item.draft) || isMine(item.who);
    const who = item.who || 'System', name = activityDisplayName(who) || updaterDisplayName(who);
    const state = item.draft ? (item.failed
      ? `<button class="chat-failed" type="button" data-chat-retry="${item.draft}" title="${escapeHtml(item.error || '')}" aria-label="${label('Not sent. Send again', '没有发送成功，重新发送')}">!</button>`
      : '<span class="chat-sending" role="status" aria-label="Sending"></span>') : '';
    const remove = item.failed ? `<button class="chat-delete" type="button" data-chat-discard="${item.draft}">${label('Remove', '去掉')}</button>`
      : item.deleteAttrs ? `<button class="chat-delete" type="button" ${item.deleteAttrs}>${label('Delete', '删除')}</button>` : '';
    const body = item.kind === 'photo'
      ? `<button class="chat-photo" type="button" ${item.id ? `data-chat-photo="${escapeHtml(item.id)}"` : 'disabled'} aria-label="${label('Photo', '照片')}, ${escapeHtml(name)}"><img alt="" ${item.url ? `src="${item.url}"` : `data-photo="${escapeHtml(item.id)}"`}></button>`
      : `<span class="chat-bubble">${escapeHtml(updaterDisplayText(item.text) || '-')}</span>`;
    return `<div class="chat-message${mine ? ' is-mine' : ''}"><span class="activity-avatar chat-face" aria-hidden="true" data-avatar-who="${escapeHtml(who)}">${escapeHtml(updaterDisplayName(who).trim().charAt(0).toUpperCase() || '•')}</span><span class="activity-who">${escapeHtml(name)}</span><div class="chat-body">${body}${state}${remove}</div></div>`;
  }
  // A picture belongs to the chat or to Records, never to both. One without a place was sent in the chat.
  const photosAt = (key, place) => (photos.get(key) || []).filter((photo) => (photo.place || 'chat') === place);
  function messagesHtml(chat) {
    const saved = [...chat.comments, ...photosAt(chat.key, 'chat').map((photo) => ({ kind:'photo', id:photo.id, who:photo.by, at:photo.at }))]
      .map((item, index) => ({ item, index, time:Number.isFinite(millis(item.at)) ? millis(item.at) : -1 }))
      .sort((a, b) => a.time - b.time || a.index - b.index).map(({ item }) => item);
    const list = saved.concat((drafts.get(chat.key) || []).filter((item) => item.place !== 'record'));
    if (!list.length) return `<p class="chat-empty">${label('No comments yet.', '暂无备注。')}</p>`;
    return list.map((item, index) => {
      // The time stands above a message that comes more than five minutes after the one before.
      const time = index && millis(item.at) - millis(list[index - 1].at) < 300000 ? '' : timeLabel(item.at);
      return (time ? `<p class="chat-time">${escapeHtml(time)}</p>` : '') + messageHtml(item);
    }).join('');
  }
  function recordPhotosHtml(key) {
    if (!/:\d+$/.test(key)) return '';
    const saved = photosAt(key, 'record').map((photo) => `<button type="button" data-chat-photo="${escapeHtml(photo.id)}" aria-label="${label('Photo', '照片')}"><img alt="" data-photo="${escapeHtml(photo.id)}"></button>`);
    const waiting = (drafts.get(key) || []).filter((item) => item.place === 'record').map((item) => `<div class="record-draft"><img alt="" src="${item.url}">${item.failed
      ? `<button type="button" data-chat-retry="${item.draft}" title="${escapeHtml(item.error || '')}">${label('Try again', '重试')}</button><button type="button" data-chat-discard="${item.draft}">${label('Remove', '去掉')}</button>`
      : '<span class="chat-sending" role="status" aria-label="Uploading"></span>'}</div>`);
    return `${saved.join('')}${waiting.join('')}<button type="button" class="record-add" data-record-add>${svg(ICONS.photo)}<span>${label('Add photo', '添加照片')}</span></button>`;
  }
  function paint(key, toEnd = false) {
    const chat = chats.get(key);
    if (!chat) return;
    boxes(key).forEach((box) => {
      const scroll = box.querySelector('.chat-scroll'), top = scroll.scrollTop, height = scroll.scrollHeight;
      box.querySelector('.chat-list').innerHTML = messagesHtml(chat);
      // column-reverse: 0 is the newest message. Someone who reads further up stays where they are.
      scroll.scrollTop = toEnd || top > -40 ? 0 : top - (scroll.scrollHeight - height);
    });
    document.querySelectorAll('[data-record-photos]').forEach((grid) => { if (grid.dataset.recordPhotos === key) grid.innerHTML = recordPhotosHtml(key); });
    fillPhotos();
  }

  // ---- Pictures

  function photoUrl(id) {
    if (!files.has(id)) {
      const file = send(`${apiBase}/cbs-case-photos/${encodeURIComponent(id)}`).then((response) => { if (!response.ok) throw Error('Photo unavailable'); return response.blob(); }).then((blob) => URL.createObjectURL(blob));
      file.catch(() => files.delete(id));
      files.set(id, file);
    }
    return files.get(id);
  }
  function fillPhotos() {
    document.querySelectorAll('img[data-photo]:not([src])').forEach((image) => {
      if (image.closest('[hidden]')) return;
      photoUrl(image.dataset.photo).then((url) => { image.src = url; }, () => { image.alt = label('Photo unavailable', '照片打不开'); });
    });
  }
  async function loadPhotos(key) {
    const chat = chats.get(key), before = sent;
    if (!chat?.photoRow || sending.has(key)) return; // deliver() reads them again when it is done
    try {
      const response = await send(`${apiBase}/cbs-case-photos?kind=${chat.kind}&rows=${chat.photoRows.join(',')}`, { cache:'no-store' });
      const list = response.ok ? (await response.json()).photos || [] : null;
      if (sending.has(key)) return;
      if (before !== sent) return void loadPhotos(key);
      if (!list || JSON.stringify(list) === JSON.stringify(photos.get(key) || [])) return;
      photos.set(key, list);
      paint(key);
    } catch {}
  }
  async function jpeg(file) {
    let picture;
    try { picture = await createImageBitmap(file); } catch { throw Error(label('This picture could not be read.', '这张图片读不了。')); }
    for (let side = 1800, quality = .82; ; side *= .8, quality = Math.max(.6, quality - .06)) {
      const scale = Math.min(1, side / Math.max(picture.width, picture.height)), canvas = document.createElement('canvas');
      canvas.width = Math.max(1, Math.round(picture.width * scale)); canvas.height = Math.max(1, Math.round(picture.height * scale));
      const context = canvas.getContext('2d');
      context.fillStyle = '#fff'; context.fillRect(0, 0, canvas.width, canvas.height);
      context.drawImage(picture, 0, 0, canvas.width, canvas.height);
      const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', quality));
      if (blob && (blob.size <= PHOTO_BYTES || side < 400)) { picture.close(); return blob; }
    }
  }
  const base64 = (blob) => new Promise((resolve, reject) => { const reader = new FileReader(); reader.onload = () => resolve(String(reader.result).split(',')[1]); reader.onerror = () => reject(reader.error); reader.readAsDataURL(blob); });
  function openPhoto(id) {
    const dialog = document.createElement('dialog');
    dialog.className = 'chat-viewer';
    dialog.innerHTML = `<div><button type="button" data-viewer-delete>${label('Delete', '删除')}</button><button type="button" data-viewer-close>${label('Close', '关闭')}</button></div><img alt="${label('Photo', '照片')}">`;
    photoUrl(id).then((url) => { dialog.querySelector('img').src = url; }, () => {});
    dialog.addEventListener('close', () => dialog.remove());
    dialog.addEventListener('click', async (event) => {
      if (event.target === dialog || event.target.closest('[data-viewer-close]')) return dialog.close();
      const button = event.target.closest('[data-viewer-delete]');
      if (!button || !confirm(label('Delete this photo?', '确认删除这张照片？'))) return;
      button.disabled = true;
      try {
        await post(`cbs-case-photos/${encodeURIComponent(id)}/delete`, {});
        photos.forEach((list, key) => { if (list.some((photo) => photo.id === id)) { photos.set(key, list.filter((photo) => photo.id !== id)); paint(key); } });
        dialog.close();
      } catch (error) { alert(error.message); button.disabled = false; }
    });
    document.body.append(dialog);
    dialog.showModal();
  }

  // ---- Sending: a message shows at once and goes to the server one at a time, in order.

  async function post(path, body) {
    const response = await send(`${apiBase}/${path}`, { method:'POST', headers:{ 'Content-Type':'application/json' }, body:JSON.stringify(body) });
    if (response.status === 413) throw Error(label('This picture is too large.', '这张图片太大。'));
    const data = await parseJson(response);
    if (!response.ok) throw Error(data.error || label('Not sent.', '没有发送成功。'));
    return data;
  }
  function add(key, items) {
    drafts.set(key, [...(drafts.get(key) || []), ...items.map((item) => ({ ...item, draft:nextDraft++, who:me(), at:new Date().toISOString() }))]);
    paint(key, true);
    void deliver(key);
  }
  function drop(key, draft) {
    const left = (drafts.get(key) || []).filter((item) => item !== draft);
    if (left.length) drafts.set(key, left); else drafts.delete(key);
  }
  async function deliver(key) {
    if (sending.has(key)) return;
    sending.add(key);
    try {
      let draft;
      while ((draft = (drafts.get(key) || []).find((item) => !item.failed))) {
        const { kind, id, photoRow } = chats.get(key);
        try {
          const updatedBy = await currentUpdater();
          if (!updatedBy) throw Error(label('Your signed-in account could not be identified. Refresh the page and try again.', '无法识别登录账号，请刷新页面再试。'));
          if (draft.kind === 'photo') {
            draft.blob ||= await jpeg(draft.file);
            const { photo } = await post('cbs-case-photos', { kind, rowNumber:photoRow, photo:await base64(draft.blob), place:draft.place, updatedBy });
            files.set(photo.id, Promise.resolve(draft.url));
            photos.set(key, [...(photos.get(key) || []), { ...photo, place:photo.place || draft.place }]);
          } else {
            const passenger = kind === 'passenger';
            const { record } = await post(`${passenger ? 'cbs-cases' : 'cbs-unresolved-baggage'}/${encodeURIComponent(id)}/update`, passenger ? { type:'comment', comment:draft.text, updatedBy } : { action:'comment', comment:draft.text, updatedBy });
            saveRecord(key, record, draft);
          }
          drop(key, draft); sent++;
        } catch (error) { draft.failed = true; draft.error = error.message; }
        paint(key);
      }
    } finally { sending.delete(key); }
    void window.cbsDataCache?.check();
    sync([key]);
  }
  function saveRecord(key, record, draft) {
    const chat = chats.get(key), passenger = chat.kind === 'passenger';
    const same = (row) => String(row.rowNumber) === String(chat.id) && row.source !== 'wrongBaggage';
    const merge = (rows) => (rows || []).map((row) => same(row) && record ? { ...row, ...record } : row);
    if (passenger) { window._cbsRows = merge(window._cbsRows); window._cbsRowsSignature = ''; }
    else window._unresolvedBaggageSourceRows = merge(window._unresolvedBaggageSourceRows);
    const event = (record?.updateEvents || []).filter((item) => item.key === 'comment').at(-1);
    const at = event?.at || draft.at, text = new Map(event?.fields || []).get('Comment') || draft.text;
    // The list may have been read again meanwhile, with this comment already in it.
    if (chat.comments.some((item) => item.at === at && item.text === text)) return;
    chat.comments.push({ kind:'comment', who:event?.by || draft.who, text, at, deleteAttrs:`${passenger ? 'data-delete-case-comment' : 'data-delete-unresolved-comment'} data-case-id="${escapeHtml(chat.id)}" data-comment-at="${escapeHtml(at)}" data-comment-text="${escapeHtml(text)}"` });
  }

  // ---- Live: what others send appears by itself, also while someone writes or has the panel open.

  const onScreen = () => [...new Set([...document.querySelectorAll('[data-chat]')].filter((box) => box.getClientRects().length).map((box) => box.dataset.chat))];
  function readRows(kind) {
    if (lists.has(kind)) return lists.get(kind);
    const onhand = kind === 'onhand';
    const params = cbsListParams(onhand && activeCbsSection !== 'shipment' ? activeCbsGroup : null);
    const read = send(`${apiBase}/${onhand ? 'cbs-unresolved-baggage' : 'cbs-cases'}${params}`, { cache:'no-store' })
      .then(async (response) => { if (!response.ok) throw Error('Case list unavailable'); return (await response.json()).rows || []; })
      .finally(() => { if (lists.get(kind) === read) lists.delete(kind); });
    lists.set(kind, read);
    return read;
  }
  async function loadComments(key) {
    const chat = chats.get(key), before = sent;
    if (!chat || sending.has(key)) return;
    const onhand = chat.kind === 'onhand';
    const run = (runs.get(key) || 0) + 1;
    runs.set(key, run);
    let rows;
    try { rows = await readRows(onhand ? 'onhand' : 'passenger'); } catch { return; } // the next refresh of the page brings them
    if (sending.has(key) || runs.get(key) !== run) return; // a newer read is on its way
    if (before !== sent) return loadComments(key); // read before the last own message was saved
    const now = chats.get(key), numbers = now.photoRows.map(String);
    const mine = rows.filter((row) => numbers.includes(String(row.rowNumber)) && (row.source === 'wrongBaggage') === (now.kind === 'wrong'));
    if (!mine.length) return;
    const items = onhand
      ? onHandActivityItems({ ...mine[0], history:mine }, mine.flatMap((row) => row.updateEvents || []), mine.find((row) => String(row.rowNumber) === String(now.id)) || null)
      : passengerActivityItems(mine[0]);
    const comments = items.filter((item) => item.kind === 'comment');
    if (JSON.stringify(comments) === JSON.stringify(now.comments)) return;
    now.comments = comments;
    paint(key);
  }
  function sync(keys = onScreen()) {
    if (document.hidden) return; // read when the window is shown again
    keys.forEach((key) => { void loadComments(key); void loadPhotos(key); });
  }
  let waiting = 0, wanted = new Set();
  // An event of the server names what changed, not the change: only a chat on screen is read again.
  function live(event) {
    let path = '';
    try { path = JSON.parse(event.data).path || ''; } catch {}
    const photo = path.startsWith('/cbs-case-photos'), row = path.match(/^\/cbs-(cases|unresolved-baggage)\/(\d+)\//);
    if (!photo && !row) return;
    onScreen().forEach((key) => {
      const chat = chats.get(key);
      if (photo || (row[1] === 'cases') === (chat.kind !== 'onhand') && chat.photoRows.map(String).includes(row[2])) wanted.add(`${photo ? 'photo' : 'comment'} ${key}`);
    });
    if (!wanted.size || document.hidden) return wanted.clear();
    clearTimeout(waiting);
    waiting = setTimeout(() => {
      const list = [...wanted]; wanted = new Set();
      lists.clear(); // a read that began before this change may miss it
      list.forEach((item) => { const at = item.indexOf(' '), key = item.slice(at + 1); void (item.startsWith('photo') ? loadPhotos(key) : loadComments(key)); });
    }, 80);
  }

  // ---- The card

  function stageTiles(form) {
    const select = form.match(/<select\b[^>]*data-(?:cbs-stage-select|unresolved-action)[^>]*>([\s\S]*?)<\/select>/)?.[1];
    if (!select) return form.includes('data-update-mode="reopen"') ? [{ value:'reopen', text:label('Reopen', '重新开启'), next:true }] : [];
    return [...select.matchAll(/<option value="([^"]*)"([^>]*)>([^<]*)<\/option>/g)].map(([, value, attrs, text]) => ({ value, text, next:/\bselected\b/.test(attrs) }));
  }
  const tileHtml = ({ value, text, next }) => `<button type="button" class="chat-tile${next ? ' is-next' : ''}" data-chat-stage="${escapeHtml(value)}" data-title="${text}"><span>${svg(ICONS[TILES[value]?.[0]] || ICONS.file)}</span>${TILES[value]?.[1] || text}</button>`;
  // items: comments and emails. form: the stage or resolution form of the case, shown behind its tile.
  function html(items, { kind, id = '', photoRow = '', photoRows = [], canComment = false, form = '' }) {
    const key = `${kind}:${photoRow || id}`;
    const sorted = items.filter(Boolean);
    chats.set(key, { key, kind, id, photoRow, photoRows:(photoRows.length ? photoRows : [photoRow]).slice(0, 50), comments:sorted.filter((item) => item.kind === 'comment') });
    const filter = window._caseActivityFilter === 'email' ? 'email' : 'comment';
    const emails = sorted.filter((item) => item.kind === 'email').map((item, index) => ({ item, index, time:millis(item.at) || 0 })).sort((a, b) => b.time - a.time || b.index - a.index).map(({ item }) => item);
    const days = [];
    emails.forEach((item) => { const day = activityDayLabel(item.at); if (days.at(-1)?.day !== day) days.push({ day, items:[] }); days.at(-1).items.push(item); });
    const emailHtml = days.map(({ day, items:list }) => `<div class="activity-group"><div class="activity-day"><span>${escapeHtml(day)}</span></div>${list.map((item) => activityItemHtml(item)).join('')}</div>`).join('') || `<p class="activity-empty">${label('Nothing here yet.', '暂无记录。')}</p>`;
    const tabs = [['comment', label('Comments', '备注'), COMMENTS_ICON], ['email', label('Emails', '邮件')]].map(([value, text, icon]) => `<button type="button" role="tab" data-chat-tab="${value}" class="${value === filter ? 'is-active' : ''}" aria-selected="${value === filter}"${icon ? ` title="${text}" aria-label="${text}"` : ''}>${icon || text}</button>`).join('');
    const stages = stageTiles(form), hasPhotos = Boolean(photoRow);
    const reopen = stages.find((stage) => stage.value === 'reopen');
    const box = canComment
      ? `<textarea name="comment" rows="1" maxlength="480" placeholder="${label('Write a comment...', '写备注……')}" aria-label="${label('Write a comment', '写备注')}">${escapeHtml(texts.get(key) || '')}</textarea><button class="chat-send" type="submit" aria-label="${label('Send', '发送')}" title="${label('Send', '发送')}">${svg(ICONS.plane)}</button>`
      : reopen ? `<button class="chat-reopen" type="button" data-chat-stage="reopen" data-title="${reopen.text}">${reopen.text}</button>` : `<span class="chat-closed">${label('This case is closed.', '案件已关闭。')}</span>`;
    const bar = canComment || stages.length || hasPhotos ? `<form class="chat-bar">${box}</form>` : '';
    // The four squares of the app, at the right of the tabs; a cross while the panel is open.
    const more = stages.length || hasPhotos ? `<button class="chat-more" type="button" data-chat-more aria-expanded="false" title="${label('Photos and updates', '照片和更新')}" aria-label="${label('Photos and updates', '照片和更新')}">${MORE_ICON}${svg(ICONS.close)}</button>` : '';
    const photoTile = hasPhotos ? `<button type="button" class="chat-tile" data-chat-album><span>${svg(ICONS.photo)}</span>${label('Photo', '照片')}</button><input type="file" accept="image/*" multiple hidden data-chat-files>` : '';
    return `<section class="case-activity case-chat" data-chat="${escapeHtml(key)}" data-activity-filter-value="${filter}" data-case-kind="${escapeHtml(kind)}" data-case-id="${escapeHtml(id)}"><div class="chat-top"><div class="chat-tabs" role="tablist">${tabs}</div>${more}</div>
      <div class="chat-panel chat-tiles" hidden>${photoTile}${stages.map(tileHtml).join('')}</div>
      <div class="chat-panel chat-form" hidden><div class="chat-form-head"><button type="button" data-chat-back aria-label="${label('Back', '返回')}">${svg(ICONS.back)}</button><strong></strong></div>${form}</div>
      <div class="chat-scroll" tabindex="0"><div class="chat-list">${messagesHtml(chats.get(key))}</div></div><div class="case-activity-list">${emailHtml}</div><div class="chat-notice"></div>${bar}</section>`;
  }
  function show(box, name) {
    touched = Date.now();
    box.querySelector('.chat-tiles').hidden = name !== 'tiles';
    box.querySelector('.chat-form').hidden = name !== 'form';
    const more = box.querySelector('[data-chat-more]');
    more?.classList.toggle('is-open', Boolean(name));
    more?.setAttribute('aria-expanded', String(Boolean(name)));
    syncCaseProgressHeights();
    // Reopen stands at the bottom of a chat, its form at the top.
    if (name) box.querySelector('.chat-top').scrollIntoView({ block:'nearest' });
  }
  function grow(area) {
    area.style.height = 'auto';
    area.style.height = `${Math.min(132, area.scrollHeight + 2)}px`;
    area.closest('.chat-bar').classList.toggle('has-text', Boolean(area.value.trim()));
  }
  function submit(box) {
    const area = box.querySelector('.chat-bar textarea'), text = area?.value.trim();
    if (!text) return;
    area.value = ''; texts.delete(box.dataset.chat); grow(area); area.focus();
    add(box.dataset.chat, [{ kind:'comment', text }]);
  }
  function addFiles(key, list, place = 'chat') {
    const pictures = [...list].filter((file) => file.type.startsWith('image/'));
    if (pictures.length) add(key, pictures.map((file) => ({ kind:'photo', place, file, url:URL.createObjectURL(file) })));
  }

  function pickRecordPhotos(key) {
    // The input is not part of the page: a refresh of the card while the file window is open would drop it.
    const input = Object.assign(document.createElement('input'), { type:'file', accept:'image/*', multiple:true });
    input.addEventListener('change', () => addFiles(key, input.files, 'record'));
    input.click();
  }
  function redo(key, number, discard) {
    const draft = (drafts.get(key) || []).find((item) => String(item.draft) === number);
    if (!draft) return;
    if (discard) drop(key, draft); else draft.failed = false;
    paint(key);
    if (!discard) void deliver(key);
  }

  document.addEventListener('click', (event) => {
    const photo = event.target.closest?.('[data-chat-photo]');
    if (photo) return openPhoto(photo.dataset.chatPhoto);
    const hit = (name) => event.target.closest?.(`[${name}]`);
    const grid = hit('data-record-photos'), box = hit('data-chat');
    if (grid && hit('data-record-add')) return pickRecordPhotos(grid.dataset.recordPhotos);
    if (!box && !grid) return;
    const key = box ? box.dataset.chat : grid.dataset.recordPhotos, again = hit('data-chat-retry'), away = hit('data-chat-discard');
    if (again || away) return redo(key, again?.dataset.chatRetry || away.dataset.chatDiscard, Boolean(away));
    if (!box) return;
    const tab = hit('data-chat-tab'), stage = hit('data-chat-stage');
    if (tab) {
      window._caseActivityFilter = box.dataset.activityFilterValue = tab.dataset.chatTab;
      box.querySelectorAll('[data-chat-tab]').forEach((item) => { item.classList.toggle('is-active', item === tab); item.setAttribute('aria-selected', String(item === tab)); });
      syncCaseProgressHeights();
    } else if (hit('data-chat-more')) show(box, box.querySelector('.chat-panel:not([hidden])') ? '' : 'tiles');
    else if (hit('data-chat-back')) show(box, 'tiles');
    else if (hit('data-chat-album')) box.querySelector('[data-chat-files]').click();
    else if (stage) {
      const select = box.querySelector('[data-cbs-stage-select],[data-unresolved-action]');
      if (select) { select.value = stage.dataset.chatStage; select.dispatchEvent(new Event('change', { bubbles:true })); }
      box.querySelector('.chat-form-head strong').textContent = stage.dataset.title;
      show(box, 'form');
      box.querySelector('.chat-form form')?.querySelector('input:not([type="hidden"],[type="radio"],[type="file"]):not(:disabled),textarea,[data-cbs-inline-fields] select,.unresolved-update-fields select')?.focus({ preventScroll:true });
    }
  });
  document.addEventListener('change', (event) => {
    if (!event.target.matches?.('[data-chat-files]')) return;
    const box = event.target.closest('[data-chat]');
    addFiles(box.dataset.chat, event.target.files);
    event.target.value = '';
    show(box, '');
    box.querySelector('[data-chat-tab="comment"]').click(); // where the pictures appear
  });
  document.addEventListener('input', (event) => {
    if (!event.target.matches?.('.chat-bar textarea')) return;
    texts.set(event.target.closest('[data-chat]').dataset.chat, event.target.value);
    grow(event.target);
  });
  document.addEventListener('keydown', (event) => {
    // Enter sends, Shift+Enter starts a new line; Enter that only picks a word in a Chinese input method does neither.
    if (event.key !== 'Enter' || event.shiftKey || event.isComposing || event.keyCode === 229 || !event.target.matches?.('.chat-bar textarea')) return;
    event.preventDefault();
    submit(event.target.closest('[data-chat]'));
  });
  document.addEventListener('submit', (event) => {
    if (!event.target.matches?.('.chat-bar')) return;
    event.preventDefault();
    submit(event.target.closest('[data-chat]'));
  });
  // Where the cursor stands, so that a refresh of the page can put it back in the new input box.
  const inBox = (node) => Boolean(node?.matches?.('.chat-bar textarea'));
  const note = (area) => { cursor = { key:area.closest('[data-chat]').dataset.chat, start:area.selectionStart, end:area.selectionEnd }; };
  document.addEventListener('focusin', (event) => { if (inBox(event.target)) note(event.target); else cursor = null; });
  document.addEventListener('selectionchange', () => { if (inBox(document.activeElement)) note(document.activeElement); });
  // A rendering removes the box and may report this too: then the box is gone by the time the page is idle.
  document.addEventListener('focusout', (event) => { if (inBox(event.target)) setTimeout(() => { if (event.target.isConnected && document.activeElement !== event.target) cursor = null; }); });
  document.addEventListener('pointerdown', (event) => { if (!event.target.closest?.('.chat-bar')) cursor = null; }, true);
  document.addEventListener('compositionstart', (event) => { composing = inBox(event.target); });
  document.addEventListener('compositionend', () => { composing = false; });
  document.addEventListener('visibilitychange', () => sync());
  document.addEventListener('paste', (event) => {
    const box = event.target.matches?.('.chat-bar textarea') && event.target.closest('[data-chat]');
    if (!box || !chatOf(box)?.photoRow || !event.clipboardData.files.length) return;
    event.preventDefault();
    addFiles(box.dataset.chat, event.clipboardData.files);
  });

  // Pictures are read when a case comes into view, and again after every rendering of the list.
  const seen = new IntersectionObserver((entries) => entries.forEach(({ isIntersecting, target }) => {
    if (!isIntersecting) return;
    seen.unobserve(target);
    const area = target.querySelector('.chat-bar textarea');
    if (area) grow(area);
    void loadPhotos(target.dataset.chat);
    fillPhotos();
  }));
  document.addEventListener('DOMContentLoaded', () => {
    const watch = () => document.querySelectorAll('[data-chat]:not([data-watched])').forEach((box) => {
      box.dataset.watched = ''; seen.observe(box);
      const area = cursor?.key === box.dataset.chat && document.activeElement === document.body && box.querySelector('.chat-bar textarea');
      if (area) { const { start, end } = cursor; area.focus({ preventScroll:true }); area.setSelectionRange(start, end); }
      const scroll = box.querySelector('.chat-scroll');
      if (places.get(box.dataset.chat)) scroll.scrollTop = places.get(box.dataset.chat);
      scroll.addEventListener('scroll', () => { if (scroll.isConnected) places.set(box.dataset.chat, scroll.scrollTop < -40 ? scroll.scrollTop : 0); }, { passive:true });
    });
    new MutationObserver(watch).observe(document.body, { childList:true, subtree:true });
    watch();
    // The account is known a moment after the page: then own messages move to the right.
    if (window.firebase?.apps?.length) firebase.auth().onAuthStateChanged(() => chats.forEach((_chat, key) => paint(key)));
  });

  return {
    html,
    live,
    sync:() => sync(),
    // The cursor may stay in an empty input box while the page is refreshed; words in it wait for that.
    idle:() => inBox(document.activeElement) && !composing && !document.activeElement.value,
    typing:() => inBox(document.activeElement) && (composing || Boolean(document.activeElement.value)),
    recordPhotos:(kind, row) => `<div class="record-photos" data-record-photos="${escapeHtml(`${kind}:${row}`)}">${recordPhotosHtml(`${kind}:${row}`)}</div>`,
    // An open panel is not closed by a live refresh while someone works in it.
    busy:() => Date.now() - touched < 120000 && Boolean(document.querySelector('.chat-panel:not([hidden])')),
  };
})();
