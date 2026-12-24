'use strict';
// LBS Shipment, FedEx: Invoice # and Price instead of BDO, with a form to update them on a saved
// shipment. The same edits are already in public/public/cbs.html and mobile/pages/cbs.html.
module.exports = [
  [
`    .case-detail-right { display:grid; gap:18px; min-width:0; }
`,
`    .case-detail-right { display:grid; gap:18px; min-width:0; }
    /* FedEx invoice and price, on the expanded shipment. */
    .shipment-invoice { display:grid; grid-template-columns:repeat(2,minmax(150px,1fr)) auto; gap:12px 14px; align-items:end; margin:0; padding:16px 18px; border:1px solid #e4e0fb; border-radius:16px; background:#fff; box-shadow:0 8px 22px rgba(76,29,149,.06); }
    .shipment-invoice h3 { grid-column:1/-1; margin:0; color:#1e1b4b; font-size:15px; }
    .shipment-invoice label { display:grid; gap:8px; min-width:0; color:#1e1b4b; font-size:13px; font-weight:800; letter-spacing:0; text-transform:none; }
    .shipment-invoice input { box-sizing:border-box; width:100%; height:44px; min-height:44px; padding:8px 12px; border:1px solid #d9d3fb; border-radius:11px; background:#fff; color:#1e1b4b; font:inherit; font-size:14px; box-shadow:none; }
    .shipment-invoice input:focus { outline:none; border-color:#7c3aed; box-shadow:0 0 0 3px rgba(124,58,237,.15); }
    .shipment-invoice button { display:inline-flex; align-items:center; gap:8px; height:44px; min-height:44px; margin:0; padding:9px 20px; border:0; border-radius:11px; background:linear-gradient(135deg,#7c3aed,#5b21b6); color:#fff; font-size:14px; font-weight:800; white-space:nowrap; box-shadow:0 8px 18px rgba(91,33,182,.28); }
    .shipment-invoice button::before { content:"\\21BB"; font-size:17px; line-height:1; }
    .shipment-invoice button:disabled { opacity:.6; }
    .shipment-invoice .status { grid-column:1/-1; margin:0; }
    @media (max-width:1100px) { .shipment-invoice { grid-template-columns:1fr; } .shipment-invoice button { justify-self:start; } }
`],
  [
`      return { event, method, category, date:event.at || row.updatedAt || row.submittedAt || '' };`,
`      return { event, method, category, invoice:String(fields.get('Invoice Number') || ''), price:String(fields.get('Price') || ''), date:event.at || row.updatedAt || row.submittedAt || '' };`],
  [
`    function paginateShipmentsByMonth(`,
`    function shipmentPriceText(price) {
      const amount = Number(price);
      return price && Number.isFinite(amount) ? \`$\${amount.toLocaleString('en-US', { minimumFractionDigits:2, maximumFractionDigits:2 })}\` : price;
    }
    function shipmentInvoiceFormHtml(row, shipment) {
      if (shipment.category !== 'fedex' || !row.rowNumber || row.source === 'wrongBaggage') return '';
      return \`<form class="shipment-invoice" data-shipment-invoice="\${escapeHtml(row.rowNumber)}"><h3>\${label('FedEx Invoice', 'FedEx 账单')}</h3><label><span>Invoice #</span><input name="invoiceNumber" value="\${escapeHtml(shipment.invoice)}" maxlength="80" autocomplete="off" placeholder="Invoice number" /></label><label><span>\${label('Price (USD)', '价格（美元）')}</span><input name="price" value="\${escapeHtml(shipment.price)}" inputmode="decimal" maxlength="20" autocomplete="off" placeholder="0.00" /></label><button type="submit">\${label('Update Invoice', '更新账单')}</button></form>\`;
    }
    function paginateShipmentsByMonth(`],
  [
`        const bdo = (shipment.event.fields || []).find(([key]) => /^BDO$/i.test(String(key)))?.[1];
`,
`        const isFedex = shipment.category === 'fedex';
        const reference = isFedex ? shipment.invoice : (shipment.event.fields || []).find(([key]) => /^BDO$/i.test(String(key)))?.[1];
        const priceCell = isFedex ? \`<td class="sheet-meta">\${shipment.price ? escapeHtml(shipmentPriceText(shipment.price)) : '<span class="sheet-empty">-</span>'}</td>\` : '';
`],
  [
`<td>\${hasValue(bdo) ? \`<span class="sheet-event"><b>BDO</b>\${escapeHtml(renderValue(bdo))}</span>\` : '<span class="sheet-empty">-</span>'}</td></tr><tr class="case-detail-row" data-shipment-detail`,
`<td>\${hasValue(reference) ? \`<span class="sheet-event"><b>\${isFedex ? 'Invoice #' : 'BDO'}</b>\${escapeHtml(renderValue(reference))}</span>\` : '<span class="sheet-empty">-</span>'}</td>\${priceCell}</tr><tr class="case-detail-row" data-shipment-detail`],
  [
`\${expanded ? '' : 'hidden'}><td colspan="5"><div class="case-detail-layout"><div class="case-progress-column">\${progress}</div><div class="case-detail-right"><div class="case-detail-content">\${caseDetails}`,
`\${expanded ? '' : 'hidden'}><td colspan="\${isFedex ? 6 : 5}"><div class="case-detail-layout"><div class="case-progress-column">\${progress}</div><div class="case-detail-right">\${shipmentInvoiceFormHtml(row, shipment)}<div class="case-detail-content">\${caseDetails}`],
  [
`<col style="width:190px"><col style="width:180px"><col></colgroup><thead><tr><th>WorldTracer #</th><th>\${label('Bag Tag', '行李牌')}</th><th>\${label('Shipment Date', '寄送日期')}</th><th>\${label('Method', '方式')}</th><th>\${label('Shipment Details', '寄送详情')}</th></tr>`,
`<col style="width:190px"><col style="width:180px">\${selectedMethod === 'fedex' ? '<col style="width:220px">' : ''}<col></colgroup><thead><tr><th>WorldTracer #</th><th>\${label('Bag Tag', '行李牌')}</th><th>\${label('Shipment Date', '寄送日期')}</th><th>\${label('Method', '方式')}</th><th>\${label('Shipment Details', '寄送详情')}</th>\${selectedMethod === 'fedex' ? \`<th>\${label('Price', '价格')}</th>\` : ''}</tr>`],
  [
`          const detailFields = (event.fields || []).filter(([, value]) => hasValue(value));
`,
`          // FedEx has no BDO; older shipments were saved with a placeholder such as 0000.
          const fedexEvent = (event.fields || []).some(([key, value]) => key === 'Shipping Method' && value === 'FedEx Delivery');
          const detailFields = (event.fields || []).filter(([key, value]) => hasValue(value) && !(fedexEvent && key === 'BDO'));
`],
  [
`    shipmentOutput?.addEventListener('keydown', (event) => {`,
`    shipmentOutput?.addEventListener('submit', async (event) => {
      const form = event.target.closest('[data-shipment-invoice]');
      if (!form) return;
      event.preventDefault();
      const button = form.querySelector('button');
      if (button.disabled) return;
      button.disabled = true;
      form.querySelector('.status')?.remove();
      try {
        const data = await requestCaseUpdate(\`cbs-cases/\${encodeURIComponent(form.dataset.shipmentInvoice)}/update\`, { ...Object.fromEntries(new FormData(form)), type:'shipping_invoice', updatedBy:await currentUpdater() });
        window._cbsRows = (window._cbsRows || []).map((row) => String(row.rowNumber) === form.dataset.shipmentInvoice && row.source !== 'wrongBaggage' ? data.record : row);
        window._cbsRowsSignature = '';
        renderShipments();
        const saved = shipmentOutput.querySelector(\`[data-shipment-invoice="\${CSS.escape(form.dataset.shipmentInvoice)}"]\`);
        saved?.insertAdjacentHTML('beforeend', \`<p class="status" role="status">\${label('Saved.', '已保存。')}</p>\`);
      } catch (error) {
        button.disabled = false;
        form.insertAdjacentHTML('beforeend', \`<p class="status err" role="alert">\${escapeHtml(error.message)}</p>\`);
      }
    });
    shipmentOutput?.addEventListener('keydown', (event) => {`],
];
