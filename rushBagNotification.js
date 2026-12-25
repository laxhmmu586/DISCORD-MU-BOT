'use strict';

function normalize(value, maxLength) {
  return String(value ?? '').trim().slice(0, maxLength).toUpperCase();
}

function notificationDetails(record = {}) {
  return {
    originalTagNumber: normalize(record.originalTagNumber, 120),
    rushTagNumber: normalize(record.rushTagNumber, 120),
    flightRows: (Array.isArray(record.flightRows) ? record.flightRows : []).map((flight) => ({
      flightDate: normalize(flight?.flightDate, 40),
      flightNumber: normalize(flight?.flightNumber, 40),
      from: normalize(flight?.from, 40),
      to: normalize(flight?.to, 40)
    }))
  };
}

function notificationIdentity(record = {}) {
  const details = notificationDetails(record);
  return {
    rushTagNumber: details.rushTagNumber.replace(/[\s-]+/g, ''),
    flightRows: details.flightRows
  };
}

function isDuplicateRushBagNotification(previousRecord = {}, nextRecord = {}) {
  const previous = notificationIdentity(previousRecord);
  const next = notificationIdentity(nextRecord);
  return Boolean(previous.rushTagNumber)
    && previous.rushTagNumber === next.rushTagNumber
    && JSON.stringify(previous.flightRows) === JSON.stringify(next.flightRows);
}

function isWorldTracerOnlyRushBagUpdate(previousRecord = {}, nextRecord = {}) {
  const previousFileNumber = normalize(previousRecord.worldTracerFileNumber, 120);
  const nextFileNumber = normalize(nextRecord.worldTracerFileNumber, 120);
  return previousFileNumber !== nextFileNumber
    && JSON.stringify(notificationDetails(previousRecord)) === JSON.stringify(notificationDetails(nextRecord));
}

function normalizedRushBagTags(record = {}) {
  return [record.originalTagNumber, record.rushTagNumber]
    .map((value) => normalize(value, 120).replace(/[\s-]+/g, ''))
    .filter(Boolean);
}

function findLinkedRushBagRecords(records = [], seed = {}) {
  const remaining = Array.isArray(records) ? [...records] : [];
  const linked = [];
  const tags = new Set(normalizedRushBagTags(seed));
  let foundAnother = true;
  while (foundAnother) {
    foundAnother = false;
    for (let index = remaining.length - 1; index >= 0; index -= 1) {
      const recordTags = normalizedRushBagTags(remaining[index]);
      if (!recordTags.some((tag) => tags.has(tag))) continue;
      linked.push(...remaining.splice(index, 1));
      recordTags.forEach((tag) => tags.add(tag));
      foundAnother = true;
    }
  }
  return linked;
}

// A bag saved in Baggage as "Outbound rush" is also a Rush Bag case. The bag form has
// no itinerary, so the case starts with the bag's own flight from LAX.
function outboundRushBagRecord(bag = {}) {
  if (normalize(bag.direction, 20) !== 'OUTBOUND' || normalize(bag.status, 80) !== 'OUTBOUND RUSH') return null;
  const originalTagNumber = normalize(bag.bagTag, 120).replace(/[\s-]+/g, '');
  const rushTagNumber = normalize(bag.rushTagNumber, 120).replace(/[\s-]+/g, '');
  if (!originalTagNumber || !rushTagNumber) return null;
  const to = normalize(bag.rushToWhere, 40);
  return {
    worldTracerFileNumber: normalize(bag.worldTracerFileNumber, 120),
    originalTagNumber,
    rushTagNumber,
    flightRows: [{
      flightDate: normalize(bag.date, 40),
      flightNumber: normalize(bag.flight, 40),
      from: 'LAX',
      // People also type a container or a note here. The LAX flights go to PVG.
      to: /^[A-Z]{3}$/.test(to) ? to : 'PVG'
    }],
    createdAt: new Date().toISOString()
  };
}

module.exports = {
  outboundRushBagRecord,
  findLinkedRushBagRecords,
  isDuplicateRushBagNotification,
  isWorldTracerOnlyRushBagUpdate
};
