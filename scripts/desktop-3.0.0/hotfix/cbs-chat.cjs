'use strict';
// LBS case page: Delivery Information with Edit under Passenger information, then chat-style comments with the
// input box under them (lbs-chat.js, lbs-chat.css), Baggage information and Records. Case Progress stays as it is.
const DELIVERY = `    function deliveryCardHtml(row) {
      const item = passengerDeliveryItem(row);
      if (!item) return '';
      const canEdit = row.rowNumber && row.source !== 'wrongBaggage';
      return \`<section class="case-delivery"><div class="case-section-heading"><span class="activity-avatar" aria-hidden="true">\${ACTIVITY_ICONS.truck}</span><h3>\${escapeHtml(item.title)}</h3>\${canEdit ? \`<button type="button" class="section-edit" data-edit-delivery="\${escapeHtml(row.rowNumber)}">\${label('Edit', '编辑')}</button>\` : ''}</div>\${item.lines.map(([text, copy]) => \`<p>\${escapeHtml(text)}\${copy ? copyButtonHtml(copy) : ''}</p>\`).join('')}</section>\`;
    }
    const deliveryEditor = document.querySelector('#delivery-editor'), deliveryEditForm = document.querySelector('#delivery-edit-form');
    function showDeliveryFields() {
      const method = deliveryEditForm.elements.deliveryPreference.value;
      deliveryEditForm.querySelectorAll('[data-delivery-for]').forEach((field) => {
        const shown = field.dataset.deliveryFor === method, input = field.querySelector('input,textarea');
        field.hidden = !shown; input.disabled = !shown; input.required = shown && input.matches('textarea');
      });
    }
    document.querySelector('#delivery-edit-close').addEventListener('click', () => deliveryEditor.close());
    deliveryEditForm.addEventListener('change', showDeliveryFields);
    document.addEventListener('click', (event) => {
      const button = event.target.closest('[data-edit-delivery]');
      if (!button) return;
      const found = (window._cbsRows || []).find((item) => String(item.rowNumber) === button.dataset.editDelivery && item.source !== 'wrongBaggage');
      if (!found) return;
      const row = mergedPassengerRow(found), lang = document.documentElement.lang;
      const area = (name, method, title) => \`<label data-delivery-for="\${method}">\${title}<textarea name="\${name}" maxlength="500">\${escapeHtml(row[name] || '')}</textarea></label>\`;
      deliveryEditForm.dataset.row = button.dataset.editDelivery;
      document.querySelector('#delivery-edit-title').textContent = label('Edit delivery information', '编辑配送信息');
      document.querySelector('#delivery-edit-save').textContent = label('Save', '保存');
      document.querySelector('#delivery-edit-fields').innerHTML = \`<fieldset class="delivery-methods" aria-label="\${label('Collection / delivery method', '取件方式')}">\${Object.entries(PirDelivery.methods).map(([value, names]) => \`<label><input type="radio" name="deliveryPreference" value="\${value}" required \${row.deliveryPreference === value ? 'checked' : ''}>\${escapeHtml(PirDelivery.pick(names, lang))}</label>\`).join('')}</fieldset>\${area('permanentAddress', 'permanent', label('Permanent address', '永久地址'))}\${area('temporaryAddress', 'temporary', label('Temporary address', '临时地址'))}<label data-delivery-for="temporary">\${label('Temporary address valid until (optional)', '临时地址有效期至（选填）')}<input name="temporaryAddressValidUntil" type="date" value="\${escapeHtml(row.temporaryAddressValidUntil || '')}"></label><p class="delivery-note">\${label('Saving does not email the passenger.', '保存不会给旅客发邮件。')}</p>\`;
      document.querySelector('#delivery-edit-error').textContent = '';
      showDeliveryFields();
      deliveryEditor.showModal();
    });
    deliveryEditForm.addEventListener('submit', async (event) => {
      event.preventDefault();
      const button = document.querySelector('#delivery-edit-save');
      button.disabled = true;
      try {
        await requestCaseUpdate(\`cbs-cases/\${encodeURIComponent(deliveryEditForm.dataset.row)}/update\`, { ...Object.fromEntries(new FormData(deliveryEditForm)), type:'delivery', updatedBy:await currentUpdater() });
        deliveryEditor.close();
        await loadCases();
      } catch (error) { document.querySelector('#delivery-edit-error').textContent = error.message; } finally { button.disabled = false; }
    });
    function passengerActivityItems(row) {`;
const DIALOG = `<dialog id="delivery-editor" class="baggage-editor"><form id="delivery-edit-form"><div class="editor-heading"><h2 id="delivery-edit-title"></h2><button type="button" id="delivery-edit-close" aria-label="Close">×</button></div><div id="delivery-edit-fields"></div><p id="delivery-edit-error" class="status err" role="alert"></p><button type="submit" id="delivery-edit-save"></button></form></dialog>
  `;
module.exports = [
  ['<script src="/cbs-data.js?v=20261101-case-counts"></script>', '<script src="/lbs-chat.js"></script><script src="/cbs-data.js?v=20261101-case-counts"></script>'],
  ['<body', '<link rel="stylesheet" href="/lbs-chat.css">\n<body'],
  ['  <dialog id="passenger-editor"', '  ' + DIALOG + '<dialog id="passenger-editor"'],
  ['    function passengerActivityItems(row) {', DELIVERY],
  // The Case Activity card, its input box and its tabs are drawn by lbs-chat.js now.
  [/    function caseActivityHtml\([\s\S]*?\n    \}\r?\n/, ''],
  [/    function filterCaseActivity\([\s\S]*?\n    \}\r?\n/, ''],
  [/    openCasesCard\?\.addEventListener\('click', \(event\) => \{\r?\n      const tab = event\.target\.closest\('\[data-activity-filter\]'\);[\s\S]*?\n    \}\);\r?\n/, ''],
  [/    openCasesCard\?\.addEventListener\('submit', async \(event\) => \{\r?\n      const form = event\.target\.closest\('\.case-activity-composer'\);[\s\S]*?\n    \}\);\r?\n/, ''],
  // Passenger case, right column: chat, Baggage information, Records.
  ["${trackingControlHtml(row, 'current')}${caseActivityHtml(passengerActivityItems(row), { kind:'passenger', id:row.source === 'wrongBaggage' ? '' : (row.rowNumber || ''), canComment:Boolean(row.rowNumber) && row.source !== 'wrongBaggage' && !isClosedCase(row), pinned:passengerDeliveryItem(row) })}",
    "${LbsChat.html(passengerActivityItems(row), { kind:row.source === 'wrongBaggage' ? 'wrong' : 'passenger', id:row.source === 'wrongBaggage' ? '' : (row.rowNumber || ''), photoRow:row.rowNumber || '', canComment:Boolean(row.rowNumber) && row.source !== 'wrongBaggage' && !isClosedCase(row), form:row.rowNumber ? trackingControlHtml(row, 'current') : '' })}"],
  // Delivery Information stands right under Passenger information, above the chat.
  ['${passengerInfoTop(detailHtml)}<div class="case-detail-layout">', '${passengerInfoTop(detailHtml)}${deliveryCardHtml(row)}<div class="case-detail-layout">'],
  ['<h3>Records</h3>${passengerRecords}</section>', "<h3>Records</h3>${passengerRecords}${LbsChat.recordPhotos(row.source === 'wrongBaggage' ? 'wrong' : 'passenger', row.rowNumber)}</section>"],
  // On-hand and Bag Room case: the same chat, with its resolutions behind the four squares.
  ["        const activityHtml = caseActivityHtml(onHandActivityItems(row, allUpdateEvents, active), { kind:'onhand', id:active?.rowNumber || '', canComment:Boolean(active) });\n", ''],
  ['<h3>Records</h3>${recordTabs}</section>', "<h3>Records</h3>${recordTabs}${LbsChat.recordPhotos('onhand', (active || row).rowNumber)}</section>"],
  ['        const progressRow = active || row;', `        const activityHtml = LbsChat.html(onHandActivityItems(row, allUpdateEvents, active), { kind:'onhand', id:active?.rowNumber || '', photoRow:(active || row).rowNumber, photoRows:row.history.map((item) => item.rowNumber), canComment:Boolean(active), form:formHtml });
        const progressRow = active || row;`],
  ['${row.bagIdentifications?.length ? BaggageGuide.cards(row.bagIdentifications, document.documentElement.lang) : ""}${formHtml}${activityHtml}', '${activityHtml}${row.bagIdentifications?.length ? BaggageGuide.cards(row.bagIdentifications, document.documentElement.lang) : ""}'],
  // The result of an Upcoming Rush update stands in the chat: its form is behind the four squares again by then.
  ['            form.append(status);\n          }\n          return;', "            (form.closest('.case-chat')?.querySelector('.chat-notice') || form).append(status);\n          }\n          return;"],
  // The cursor in an empty comment box no longer holds up the refresh of the page (see LbsChat.idle).
  ["if (window.cbsBagTagEditing || document.activeElement?.closest('form')", "if (window.cbsBagTagEditing || LbsChat.busy() || (document.activeElement?.closest('form') && !LbsChat.idle())"],
  // Someone who began to write while the list was on its way keeps the box: the refresh comes after that.
  ['        if (window._silentCbsRefresh && window._cbsRowsSignature === signature) return;', `        if (window._silentCbsRefresh && window._cbsRowsSignature === signature) return;
        if (window._silentCbsRefresh && LbsChat.typing()) { cbsRefreshQueued = true; clearTimeout(cbsRefreshTimer); cbsRefreshTimer = setTimeout(refreshCbsData, 1000); return; }`],
  ['        if (!window._silentCbsRefresh || window._unresolvedBaggageSignature !== signature) {', `        if (window._silentCbsRefresh && window._unresolvedBaggageSignature !== signature && LbsChat.typing()) { cbsRefreshQueued = true; clearTimeout(cbsRefreshTimer); cbsRefreshTimer = setTimeout(refreshCbsData, 1000); }
        else if (!window._silentCbsRefresh || window._unresolvedBaggageSignature !== signature) {`],
  // Messages and pictures of others appear at once; after a lost connection the chat catches up.
  ["      stream.addEventListener('connected', () => {", "      stream.addEventListener('connected', () => {\n        LbsChat.sync();"],
  // A browser gives up on a stream that is answered with an error, as after a network failure: open a new one.
  ["      stream.onerror = () => {", "      stream.onerror = () => {\n        if (stream.readyState === EventSource.CLOSED) setTimeout(connectCbsLiveSync, 5000);"],
  ["      stream.addEventListener('refresh', scheduleCbsLiveRefresh);", "      stream.addEventListener('refresh', LbsChat.live);\n      stream.addEventListener('refresh', scheduleCbsLiveRefresh);"],
  // The button is called Update, as in the app.
  ["includes(active) ? label('Send', '发送') : label('Update Tracking', '更新进度')", "includes(active) ? label('Send', '发送') : label('Update', '更新')"],
  ["includes(select.value) ? label('Send', '发送') : label('Update Tracking', '更新进度')", "includes(select.value) ? label('Send', '发送') : label('Update', '更新')"],
  // An edit of delivery, passenger or baggage information is no second "Create" and sent no email.
  ["      const text = String(value || '').toLowerCase();\n      if (/^final", "      const text = String(value || '').toLowerCase();\n      if (/^(?:delivery|passenger|baggage)$/.test(text)) return text;\n      if (/^final"],
  ["      const create = take((event) => event.key === 'create');", "      const create = take((event) => ['create', 'delivery', 'passenger', 'baggage'].includes(event.key));"]
];
