// Rules of the native Flight Control page (NativeDashboard.swift), run with JavaScriptCore.
// No web page is involved: Swift fetches the data, passes the JSON in, and draws what
// `dash` returns.
//
// The functions between the two marks are copied word for word from public/public/index.html,
// so tile states, warnings and acknowledgement keys are the same in the app and on the
// desktop dashboard. test/nativeDashboardCore.test.js fails when they differ.
var dash = (function () {
  "use strict";
  const nodeKeyMap = {
    CREW_APIS: "crewApis",
    GD_CHECK: "gdCheck",
    NEXTDAY_INFO: "nextDayInfo",
    NET: "net",
    CCL: "ccl",
    CC: "cc",
    INITIAL_FLIGHT: "initialFlight",
    BDT_CHG: "bdtChg",
  };
  const SY_COMPLETED_NODE_CACHE_KEY = "mufc_sy_completed_nodes_v1";
  const PERSISTENT_GREEN_NODE_KEYS = ["CREW_APIS", "GD_CHECK", "FSC", "NEXTDAY_INFO", "NET", "CCL", "CC", "INITIAL_FLIGHT", "BDT_CHG"];
  const restrictedUnder15Seats = new Set(["32A", "32B", "32C", "32J", "32K", "32L", "61A", "61B", "61C", "61J", "61K", "61L"]);
  const asvcWarningType = "ASVC SEAT/PDUG";
  let currentSy = null;
  let currentWarningAckMap = {};
  let activeSyQuery = "SY";
  let userName = "MUFC";
  let missingBags = null;
  let sending = false;
  let lastSignature = "";
  // Swift keeps this text on the iPhone (what the website keeps in localStorage).
  let savedText = "{}";
  const localStorage = { getItem: () => savedText, setItem: (_key, value) => { savedText = String(value); } };
  const currentUserName = () => reviewerDisplayName(userName);

  // ---- copied from index.html ----
  function normalizedBn(value) {
    const raw = String(value || "").trim();
    return raw ? raw.padStart(3, "0") : "";
  }

  function securityReviewPassBnSet(sy = currentSy) {
    return new Set((sy?.bnAudit || [])
      .filter((row) => row?.review?.status === "pass")
      .map((row) => normalizedBn(row.bn))
      .filter(Boolean));
  }

  function unresolvedReviewedBnCount(items = [], passBnSet = securityReviewPassBnSet()) {
    return (Array.isArray(items) ? items : []).filter((item) => {
      const bn = normalizedBn(item);
      return !bn || !passBnSet.has(bn);
    }).length;
  }

  function govWrongPassportBnList(sy = currentSy) {
    const gov = sy?.govAqq || {};
    const fromGov = Array.isArray(gov.wrongPassportBnList) ? gov.wrongPassportBnList : [];
    const fromAudit = (sy?.bnAudit || [])
      .filter((row) => /\bWrong Passport\b/i.test(String(row?.apiReason || "")))
      .map((row) => row.bn);
    return [...new Set([...fromGov, ...fromAudit].map(normalizedBn).filter(Boolean))].sort();
  }

  function webEdiIssueBnList(sy = currentSy) {
    const gov = sy?.govAqq || {};
    const rawBns = [...new Set((gov.passportCodeIssues || []).map(normalizedBn).filter(Boolean))].sort();
    if (!rawBns.length) return [];
    const issueBnSet = new Set(rawBns);
    const rows = allPassengerRecords(sy);
    const byBn = new Map(rows.map((row) => [normalizedBn(row.bn), row]).filter(([bn]) => Boolean(bn)));
    const cleanIdentityKeys = new Set();
    rows.forEach((row) => {
      const bn = normalizedBn(row.bn);
      if (!bn || issueBnSet.has(bn) || row?.deleted || row?.offloaded || row?.status === "DELETED") return;
      passengerIdentityKeys(row).forEach((key) => cleanIdentityKeys.add(key));
    });
    return rawBns.filter((bn) => {
      const row = byBn.get(bn);
      if (!row) return true;
      const keys = passengerIdentityKeys(row);
      return !keys.length || !keys.some((key) => cleanIdentityKeys.has(key));
    });
  }

  function countTriple(matchArray) {
    if (!Array.isArray(matchArray)) return ["---", "---", "---"];
    return [matchArray[1], matchArray[2], matchArray[3]].map((value) => value || "---");
  }

  function normalizeStatus(complete, issueCount = 0, locked = false) {
    if (locked) return "locked";
    if (complete) return "done";
    return issueCount > 0 ? "issue" : "pending";
  }

  function stepByKey(key) {
    const stepKey = nodeKeyMap[key] || key;
    const normalized = String(stepKey || key || "").replace(/[_\s-]+/g, "").toLowerCase();
    return (currentSy?.crewApis?.steps || []).find((step) => {
      const candidate = String(step?.key || step?.label || "").replace(/[_\s-]+/g, "").toLowerCase();
      return candidate === normalized;
    }) || null;
  }

  function readCompletedSyNodeCache() {
    try {
      const parsed = JSON.parse(localStorage.getItem(SY_COMPLETED_NODE_CACHE_KEY) || "{}");
      return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : {};
    } catch (_) {
      return {};
    }
  }

  function writeCompletedSyNodeCache(cache) {
    try {
      const savedTime = (entry) => Math.max(0, ...Object.values(entry || {}).map((item) => Date.parse(item?.savedAt || 0) || 0));
      const entries = Object.entries(cache || {})
        .sort(([, a], [, b]) => savedTime(b) - savedTime(a))
        .slice(0, 20);
      localStorage.setItem(SY_COMPLETED_NODE_CACHE_KEY, JSON.stringify(Object.fromEntries(entries)));
    } catch (_) {}
  }

  function syCompletedNodeCacheKey(sy = currentSy) {
    const flightNo = String(sy?.flightNo || "SY").toUpperCase();
    const flightDate = String(sy?.flightDate || activeSyQuery || "TODAY").toUpperCase();
    return `${flightNo}|${flightDate}`;
  }

  function completedSyNodeState(sy = currentSy) {
    return readCompletedSyNodeCache()[syCompletedNodeCacheKey(sy)] || {};
  }

  function rememberCompletedSyNode(sy, key, time) {
    if (!PERSISTENT_GREEN_NODE_KEYS.includes(key)) return;
    const cache = readCompletedSyNodeCache();
    const cacheKey = syCompletedNodeCacheKey(sy);
    cache[cacheKey] = cache[cacheKey] || {};
    cache[cacheKey][key] = {
      complete: true,
      time: String(time || "DONE"),
      savedAt: new Date().toISOString()
    };
    writeCompletedSyNodeCache(cache);
  }

  function forgetCompletedSyNode(sy, key) {
    if (!PERSISTENT_GREEN_NODE_KEYS.includes(key)) return;
    const cache = readCompletedSyNodeCache();
    const cacheKey = syCompletedNodeCacheKey(sy);
    if (!cache[cacheKey]?.[key]) return;
    delete cache[cacheKey][key];
    if (!Object.keys(cache[cacheKey]).length) delete cache[cacheKey];
    writeCompletedSyNodeCache(cache);
  }

  function fscRateSyncInfo() {
    return currentSy?.fscRateSheetSync || {};
  }

  function isFscRateSheetFilled(sync = fscRateSyncInfo()) {
    return Boolean(sync && (sync.skipped === false || sync.reason === "already synced"));
  }

  function ticketMatchAudit(sy = currentSy) {
    const checkedIn = countTriple(sy?.checkedIn).map(Number);
    const ticketed = countTriple(sy?.checkedInTicketed).map(Number);
    const ready = checkedIn.every(Number.isFinite) && ticketed.every(Number.isFinite);
    const inad = [0, 0, 0];
    warningRecordPools(sy).forEach((row) => {
      if (isDeletedPassengerRecord(row) || hasTicket(row) || !/(^|\/)INAD($|\/)/.test(rowActiveServiceCodes(row))) return;
      const cabin = String(row.cabin || row.passengerRecord?.cabin || "").toUpperCase();
      const seat = String(row.seat || row.passengerRecord?.seat || "");
      const cabinIndex = cabin.startsWith("F") ? 0 : cabin.startsWith("B") || cabin.startsWith("J") ? 1 : (/^(?:[12]|1\d)[A-Z]$/i.test(seat) ? (Number.parseInt(seat, 10) <= 2 ? 0 : 1) : 2);
      inad[cabinIndex] += 1;
    });
    const adjustedTicketed = ticketed.map((value, index) => value + inad[index]);
    const differences = checkedIn.map((value, index) => value - adjustedTicketed[index]);
    return { ready, checkedIn, ticketed, inad, adjustedTicketed, differences, match: ready && differences.every((value) => value === 0) };
  }

  function compactValue(value) {
    if (Array.isArray(value)) return value.filter(Boolean).join(", ");
    if (value && typeof value === "object") return Object.entries(value)
      .filter(([, item]) => item !== null && item !== undefined && item !== "" && item !== false)
      .map(([key, item]) => `${key}: ${Array.isArray(item) ? item.filter(Boolean).join("/") : item}`)
      .join(", ");
    return value;
  }

  function passengerName(row) {
    return row?.name || row?.passengerName || row?.paxName || "";
  }

  function passengerLookupByBn() {
    return new Map([...(currentSy?.seatMapRecords || []), ...(currentSy?.bnAudit || [])].map((row) => [String(row.bn || "").padStart(3, "0"), row.passengerRecord || row]));
  }

  function auditLookupByBn() {
    return new Map((currentSy?.bnAudit || []).map((row) => [String(row.bn || "").padStart(3, "0"), row]));
  }

  function enrichRowsWithPassengerData(rows) {
    const lookup = passengerLookupByBn();
    return (rows || []).map((row) => ({ ...(lookup.get(String(row.bn || "").padStart(3, "0")) || {}), ...row }));
  }

  function allPassengerRecords(sy = currentSy) {
    const byKey = new Map();
    [...(sy?.seatMapRecords || []), ...(sy?.bnAudit || []).map((row) => row?.passengerRecord || row)].forEach((row) => {
      const bn = String(row?.bn || "").padStart(3, "0");
      const key = bn || `${passengerName(row)}|${row?.seat || ""}|${row?.passportNo || ""}`;
      if (!key || key === "000") return;
      byKey.set(key, { ...(byKey.get(key) || {}), ...row, bn });
    });
    return [...byKey.values()];
  }

  function splitBagTag(value) {
    const text = String(value || "").trim().toUpperCase();
    const match = text.match(/((?:[A-Z]{1,3}\s*)?\d{5,12})\s*\/\s*([A-Z]{3})\b/);
    if (!match) return null;
    const tagBody = String(match[1] || "").toUpperCase().replace(/\s+/g, "").trim();
    const digits = tagBody.replace(/\D/g, "");
    if (digits.length < 6) return null;
    return { display: `${String(match[1] || "").replace(/\s+/g, " ").trim()}/${match[2]}`, key: tagBody, destination: match[2] };
  }

  function bagEntriesForRow(row) {
    const values = Array.isArray(row?.bagtags || row?.bagTags || row?.bags)
      ? (row.bagtags || row.bagTags || row.bags)
      : compactValue(row?.bagtags || row?.bagTags || row?.bags).split(/\s+\/\s+|\s*,\s*/);
    return values.map(splitBagTag).filter(Boolean).map((bag) => ({
      ...bag,
      name: passengerName(row),
      bn: row?.bn || "",
      seat: row?.seat || "",
      passportNo: row?.passportNo || "",
      ticketNo: row?.ticketNumber || row?.ticketNo || "",
      dobKey: row?.dobKey || row?.dob || ""
    }));
  }

  function hasUnknownPassengerName(row) {
    const passenger = row?.passengerRecord || {};
    const name = String(row?.name || row?.passengerName || row?.paxName || passenger.name || passenger.passengerName || passenger.paxName || "").trim().toUpperCase();
    return !name || name === "UNKNOWN" || name === "-";
  }

  function normalizeIdentityText(value) {
    return String(value || "").trim().toUpperCase().replace(/\s+/g, "");
  }

  function passengerIdentityKeys(row) {
    const ticket = normalizeIdentityText(row?.ticketNo || row?.ticketNumber);
    const passport = normalizeIdentityText(row?.passportNo);
    const dob = normalizeIdentityText(row?.dobKey || row?.dob);
    const expiry = normalizeIdentityText(row?.passportExpiryKey || row?.passportExpiry || row?.passportExp);
    const name = normalizeComparableName(passengerName(row));
    return [
      ticket && `TKT:${ticket}`,
      passport && dob && `PPT_DOB:${passport}|${dob}`,
      passport && expiry && `PPT_EXP:${passport}|${expiry}`,
      passport && name && `PPT_NAME:${passport}|${name}`,
    ].filter(Boolean);
  }

  function duplicateBagRows(sy = currentSy) {
    const groups = new Map();
    allPassengerRecords(sy).forEach((row) => {
      bagEntriesForRow(row).forEach((bag) => {
        const group = groups.get(bag.key) || [];
        group.push(bag);
        groups.set(bag.key, group);
      });
    });
    return [...groups.entries()].flatMap(([bagKey, rows]) => {
      if (rows.some(hasUnknownPassengerName)) return [];
      // Reissued BNs can repeat one passenger's bag tags. A different BN alone
      // is not a different owner; conflicting documents still require review.
      const names = new Set(rows.map((row) => normalizeComparableName(row.name)));
      const conflictingIdentity = ["passportNo", "ticketNo", "dobKey"].some((field) =>
        new Set(rows.map((row) => normalizeIdentityText(row[field])).filter(Boolean)).size > 1
      );
      if (names.size === 1 && !conflictingIdentity) return [];
      const uniquePassengers = new Set(rows.map((row) => row.bn || `${row.name}|${row.seat}`));
      if (rows.length < 2 || uniquePassengers.size < 2) return [];
      return rows.map((row) => ({ ...row, bagKey }));
    }).sort((a, b) => a.bagKey.localeCompare(b.bagKey) || Number(a.bn || 9999) - Number(b.bn || 9999));
  }

  function normalizeComparableName(name) {
    return String(name || "")
      .toUpperCase()
      .replace(/\s+/g, "")
      .replace(/\+/g, "")
      .split("/")
      .map((part) => part.replace(/(MSTR|MISS|MRS|MR|MS)$/i, ""))
      .join("/");
  }

  function duplicateNameRows(sy = currentSy) {
    const groups = new Map();
    allPassengerRecords(sy).forEach((row) => {
      if (hasUnknownPassengerName(row)) return;
      const nameKey = normalizeComparableName(passengerName(row));
      if (!nameKey) return;
      const group = groups.get(nameKey) || [];
      group.push(row);
      groups.set(nameKey, group);
    });
    return [...groups.entries()].flatMap(([nameKey, rows]) => {
      const uniqueDocuments = new Set(rows.map((row) => row.passportNo || `${row.bn}|${row.seat}`));
      if (rows.length < 2 || uniqueDocuments.size < 2) return [];
      return rows.flatMap((row) => {
        const bags = bagEntriesForRow(row);
        const base = { ...row, nameKey, ticketNo: row.ticketNumber || row.ticketNo || "" };
        return bags.length ? bags.map((bag) => ({ ...base, bagtag: bag.display, bagDestination: bag.destination })) : [{ ...base, bagtag: "", bagDestination: "" }];
      });
    }).sort((a, b) => a.nameKey.localeCompare(b.nameKey) || Number(a.bn || 9999) - Number(b.bn || 9999));
  }

  function mealCountsText(counts, showNonMeals = false) {
    return Object.entries(counts || {}).filter(([meal, count]) => (showNonMeals || meal.toUpperCase() !== "BBML") && Number(count) > 0).sort(([a], [b]) => a.localeCompare(b)).map(([meal, count]) => `${count} ${meal}`).join("\n") || "-";
  }

  function mealCountsTotal(counts) {
    return Object.entries(counts || {}).reduce((total, [meal, count]) => total + (meal.toUpperCase() === "BBML" ? 0 : (Number(count) || 0)), 0);
  }

  function mealCountsMatch(left, right) {
    const keys = new Set([...Object.keys(left || {}), ...Object.keys(right || {})].filter((meal) => meal.toUpperCase() !== "BBML"));
    return [...keys].every((key) => (Number(left?.[key]) || 0) === (Number(right?.[key]) || 0));
  }

  function formatMealFlightDate(value) {
    const match = String(value || "").toUpperCase().match(/^(\d{2})([A-Z]{3})(\d{2})$/);
    return match ? `${match[1]} ${match[2]} 20${match[3]}` : "---";
  }

  function warningRecordPools(sy = currentSy) {
    const byBn = new Map();
    const add = (row) => {
      if (!row) return;
      const passenger = row.passengerRecord || {};
      const bn = normalizedBn(row.bn || passenger.bn);
      if (!bn) return;
      byBn.set(bn, { ...(byBn.get(bn) || {}), ...passenger, ...row, passengerRecord: { ...(byBn.get(bn)?.passengerRecord || {}), ...passenger, ...row.passengerRecord } });
    };
    [sy?.seatMapRecords, sy?.bnAudit, sy?.chdList, sy?.wchList, sy?.badSeatList].forEach((list) => (list || []).forEach(add));
    return [...byBn.values()];
  }

  function rowServices(row) {
    const passenger = row?.passengerRecord || {};
    return [
      ...(row?.specialServices || []),
      ...(row?.codes || []),
      ...(row?.specialMeals || []),
      ...(row?.psmLines || []),
      ...(passenger.specialServices || []),
      ...(passenger.codes || []),
      ...(passenger.specialMeals || []),
      ...(passenger.psmLines || []),
    ].join("/").toUpperCase();
  }

  function rowActiveServiceCodes(row) {
    const passenger = row?.passengerRecord || {};
    return [
      ...(row?.specialServices || []),
      ...(row?.codes || []),
      ...(passenger.specialServices || []),
      ...(passenger.codes || []),
    ].join("/").toUpperCase();
  }

  function normalizedPassengerNameForCompare(value) {
    return String(value || "").toUpperCase().replace(/[^A-Z]/g, "");
  }

  function infantDocumentMismatchReason(row) {
    const passenger = row?.passengerRecord || {};
    const hasInfant = row?.hasInfant || passenger.hasInfant || row?.infantTicketNo || passenger.infantTicketNo;
    const age = Number(row?.ageYears ?? passenger.ageYears);
    const paxListName = String(row?.paxListName || passenger.paxListName || "").trim().toUpperCase();
    const adultName = String(passengerName(row) || passengerName(passenger) || "").trim().toUpperCase();
    if (!hasInfant || !Number.isInteger(age) || age >= 2 || !paxListName || !adultName) return "";
    if (normalizedPassengerNameForCompare(paxListName) === normalizedPassengerNameForCompare(adultName)) return "";
    return `Adult passenger ${adultName} appears to have infant document/API data ${paxListName} (age ${age}). Please verify adult passport was swiped.`;
  }

  function hasTicket(row) {
    return Boolean(row?.ticketNumber || row?.ticketNo || row?.passengerRecord?.ticketNumber || row?.passengerRecord?.ticketNo);
  }

  function hasKnownPassengerRecord(row) {
    const bn = Number(normalizedBn(row?.bn || row?.passengerRecord?.bn));
    const name = String(passengerName(row) || row?.passengerRecord?.name || "").trim().toUpperCase();
    const seat = String(row?.seat || row?.passengerRecord?.seat || "").trim().toUpperCase();
    const passport = String(row?.passportNo || row?.passengerRecord?.passportNo || "").trim();
    return bn > 0 && bn < 900 && Boolean(
      (name && name !== "UNKNOWN" && name !== "-") ||
      (seat && seat !== "---" && seat !== "-") ||
      passport
    );
  }

  function bagPieceCountFromText(value, labelPattern) {
    const text = String(value || "");
    const match = text.match(new RegExp(`${labelPattern}\\s*:?\\s*(\\d+)\\s*PC`, "i"));
    return match ? Number(match[1]) : null;
  }

  function hasPsmExbg(row) {
    const passenger = row?.passengerRecord || {};
    const lines = [
      ...(row?.psmLines || []),
      ...(passenger.psmLines || []),
      row?.text,
      row?.raw,
      row?.message,
      passenger.text,
      passenger.raw,
      passenger.message,
    ];
    return lines.some((line) => /^\s*PSM-EXBG/i.test(String(line || "")));
  }

  function bagCountMismatchReason(row) {
    if (hasPsmExbg(row)) return "";
    const reason = row?.bagReason || row?.passengerRecord?.bagReason || "";
    const allowanceCount = bagPieceCountFromText(reason, "Allowance[^;,.]*=");
    const checkedCount = bagPieceCountFromText(reason, "checked\\s+bags");
    if (!Number.isFinite(allowanceCount) || !Number.isFinite(checkedCount) || checkedCount <= allowanceCount) return "";
    return `Security Check BAG count exceeds allowance: allowance ${allowanceCount}PC, checked bags ${checkedCount}PC. Please input PSM.`;
  }

  function isDeletedPassengerRecord(row) {
    const passenger = row?.passengerRecord || {};
    if (row?.deleted || row?.offloaded || passenger.deleted || passenger.offloaded) return true;
    if (String(row?.status || "").toUpperCase() === "DELETED" || String(passenger.status || "").toUpperCase() === "DELETED") return true;
    const bn = normalizedBn(row?.bn || passenger.bn);
    const text = [
      row?.sourceText,
      passenger.sourceText,
      row?.paxInfoRaw,
      passenger.paxInfoRaw,
      ...(row?.operationHistoryLines || []),
      ...(passenger.operationHistoryLines || []),
    ].filter(Boolean).join("\n").toUpperCase();
    if (/^\s*\d+\.\s+[^\n]*\bDELETED\b/m.test(text)) return true;
    if (bn && new RegExp(`\\bDEL\\b[^\\n]*\\bBN0*${Number(bn)}\\b`).test(text)) return true;
    return false;
  }

  function warningAckKey(row) {
    if (row?.exceptionKey) return row.exceptionKey;
    if (row.warningType === asvcWarningType) {
      return [normalizedBn(row.bn), asvcWarningType, row.detail.replace(/\s+/g, " ")].join("|").toUpperCase();
    }
    return [normalizedBn(row?.bn || row?.passengerRecord?.bn), row?.seat || row?.passengerRecord?.seat || "", row?.warningType || "WARNING", row?.warningReason || ""].join("|").toUpperCase();
  }

  function exceptionKey(type, details) {
    // Bound keys to the acknowledgement API limit, including large groups.
    const canonical = (value) => Array.isArray(value) ? value.map(canonical) : value && typeof value === "object" ? Object.fromEntries(Object.keys(value).sort().map((key) => [key, canonical(value[key])])) : value;
    const text = JSON.stringify(canonical(details));
    const hashes = [2166136261, 3335557771, 1234567891, 987654319].map((seed) => {
      let hash = seed;
      for (let i = 0; i < text.length; i++) hash = Math.imul(hash ^ text.charCodeAt(i), 16777619);
      return (hash >>> 0).toString(16).padStart(8, "0");
    });
    return `EXCEPTION|${type}|${text.length}|${hashes.join("")}`.toUpperCase();
  }

  function exceptionAcknowledged(key) {
    return userHasAcknowledged(currentWarningAckMap[key] || []);
  }

  function duplicateExceptionGroups(type, rows, field) {
    const groups = new Map();
    rows.forEach((row) => {
      const group = String(row[field] || "");
      if (!groups.has(group)) groups.set(group, []);
      groups.get(group).push(row);
    });
    return [...groups].map(([label, members]) => {
      const identities = [...new Set(members.map((row) => JSON.stringify([row.bn, passengerName(row), row.passportNo, row.ticketNo || row.ticketNumber, row.dob || row.dobKey, row.passportExpiry, row.seat, type === "DUP_BAG" ? row.display : ""])))].sort();
      return { label, key: exceptionKey(type, [label, identities]), rows: members };
    });
  }

  function passportExceptionKey(item, sy = currentSy) {
    const bns = new Set((item.bns || []).map((bn) => normalizedBn(bn)).sort());
    const identities = allPassengerRecords(sy).filter((row) => bns.has(normalizedBn(row.bn))).map((row) => [row.bn, passengerName(row), row.passportNo, row.ticketNo || row.ticketNumber, row.hasInfant, row.infantName]).sort((a, b) => String(a[0]).localeCompare(String(b[0])));
    return exceptionKey("DUP_PSPT", [item.passportNo, item.dob, item.passportExpiry, [...bns], identities]);
  }

  function unresolvedDuplicatePassports(sy = currentSy) {
    return (sy?.govAqq?.duplicatePassports || []).filter((item) => !exceptionAcknowledged(passportExceptionKey(item, sy)));
  }

  function mealExceptionKey(sy = currentSy) {
    return exceptionKey("MEAL_ORDER", [sy?.reservationTicketed, sy?.spml?.email?.found, sy?.spml?.email?.cabinCounts, sy?.spml?.email?.countsByCabin, sy?.spml?.email?.counts, sy?.spml?.preorderByCabin]);
  }

  function userHasAcknowledged(ackList = [], user = currentUserName()) {
    const target = String(user || "").trim().toLowerCase();
    return (ackList || []).some((ack) => String(ack?.by || "").trim().toLowerCase() === target);
  }

  function applyWarningAck(rows = []) {
    return rows.map((row) => {
      const acknowledgements = Array.isArray(currentWarningAckMap[warningAckKey(row)]) ? currentWarningAckMap[warningAckKey(row)] : [];
      const ownAck = acknowledgements.find((ack) => String(ack?.by || "").trim().toLowerCase() === currentUserName().toLowerCase());
      return {
        ...row,
        warningKey: warningAckKey(row),
        acknowledgements,
        acknowledgedBy: ownAck?.by || "",
        acknowledgedAt: ownAck?.at || "",
      };
    });
  }

  function buildWarningRows(sy = currentSy) {
    const rows = [];
    const addWarning = (row, type, reason) => rows.push({ ...row, warningType: type, warningReason: reason, _panelCard: "warning" });
    for (const row of warningRecordPools(sy)) {
      if (isDeletedPassengerRecord(row) || hasUnknownPassengerName(row)) continue;
      const bn = normalizedBn(row.bn || row.passengerRecord?.bn);
      const seat = String(row.seat || row.passengerRecord?.seat || "").toUpperCase();
      const age = Number(row.ageYears ?? row.passengerRecord?.ageYears);
      const services = rowServices(row);
      const activeServiceCodes = rowActiveServiceCodes(row);
      if (restrictedUnder15Seats.has(seat) && Number.isInteger(age) && age < 15) {
        addWarning(row, "EXIT/RESTRICTED SEAT", `${seat} passenger is under 15 by DOB/age (${age}).`);
      }
      if (hasKnownPassengerRecord(row) && !hasTicket(row)) {
        addWarning(row, "NO TICKET", "Passenger has no ticket number in the record.");
      }
      const infantDocReason = infantDocumentMismatchReason(row);
      if (infantDocReason) {
        addWarning(row, "INF DOC", infantDocReason);
      }
      if (/WCHC/.test(activeServiceCodes)) {
        addWarning(row, "WCHC", "Passenger has WCHC wheelchair service.");
      }
      if (row.hasBadSeat || row.passengerRecord?.hasBadSeat) {
        addWarning(row, "BAD SEAT", row.badSeatReason || row.passengerRecord?.badSeatReason || "PD CKIN/BAD includes CKIN BAD SEAT.");
      }
      const bagMismatchReason = bagCountMismatchReason(row);
      if (bagMismatchReason) {
        addWarning(row, "BAG PSM", bagMismatchReason);
      }
    }
    for (const row of sy?.infTicketAudit || []) {
      if (!row.infantTicketNo) {
        addWarning({
          name: row.adultName,
          ticketNo: row.adultTicketNo,
          infantTicketNo: "",
          infantName: row.infantName,
          seat: "",
          bn: "INF"
        }, "INF TKT", `${row.adultName || "Adult passenger"} has adult ticket ${row.adultTicketNo || "missing"}, but the infant ticket${row.infantName ? ` for ${row.infantName}` : ""} is missing.`);
      }
    }
    for (const row of sy?.psmList || []) {
      if (row.type === asvcWarningType) {
        addWarning(row, asvcWarningType, "Please notify MU or KK.");
      }
    }
    return applyWarningAck(rows.sort((a, b) => Number(a.bn || 9999) - Number(b.bn || 9999) || String(a.warningType || "").localeCompare(String(b.warningType || ""))))
      .filter((row) => row.warningType !== asvcWarningType || !userHasAcknowledged(row.acknowledgements));
  }

  function ckinNbrdLines(row) {
    if (row?.offloaded) return [];
    const gateComments = Array.isArray(row?.passengerRecord?.gateComments) ? row.passengerRecord.gateComments : [];
    return gateComments
      .map((line) => String(line || "").trim())
      .filter((line) => /^CKIN\s+NBRD\b/i.test(line));
  }

  function ckinNbrdDetails(row) {
    return ckinNbrdLines(row);
  }

  function rowHasCkinNbrdIssue(row) {
    return ckinNbrdLines(row).length > 0;
  }

  function nbrdRowsWithAcknowledgements(sy = currentSy) {
    return applyWarningAck(enrichRowsWithPassengerData((sy?.bnAudit || []).filter(rowHasCkinNbrdIssue)));
  }

  function unacknowledgedNbrdCount(sy = currentSy, rows = nbrdRowsWithAcknowledgements(sy)) {
    return rows.filter((row) => !(row.acknowledgements || []).length).length;
  }

  function reviewerDisplayName(value) {
    return String(value || "MUFC").trim().replace(/@.*$/, "") || "MUFC";
  }

  function syRenderSignature(sy) {
    if (!sy) return "";
    const steps = (sy.crewApis?.steps || []).map((step) => [step.key || step.label, step.time || "", Boolean(step.complete), Boolean(step.searched)].join(":"));
    const gov = sy.govAqq || {};
    const govSignature = [
      gov.duplicatePassports,
      gov.aqqTclBnList,
      gov.govDtaBnList,
      gov.passportExpBnList,
      gov.passportExpiringSoonBnList,
      govWrongPassportBnList(sy),
      gov.missingApiBnList,
      gov.infApiIssueDetails || gov.infApiBnList,
    ];
    const nbrdSignature = (sy.bnAudit || []).filter(rowHasCkinNbrdIssue).map((row) => [row.bn, row.seat, ckinNbrdDetails(row).join("|")]);
    const warningSignature = buildWarningRows(sy).map((row) => [row.bn, row.seat, row.warningType, row.warningReason, (row.acknowledgements || []).length]);
    return JSON.stringify([sy.flightNo, sy.flightDate, sy.gate, sy.bdt, sy.sd, sy.ed, sy.reservation, sy.reservationTicketed, sy.checkedIn, sy.checkedInTicketed, sy.spml || {}, sy.jcsy, steps, sy.chdList || [], govSignature, webEdiIssueBnList(sy), nbrdSignature, warningSignature, sy.psmList || [], sy.wchList || [], sy.infTicketAudit || [], ticketMatchAudit(sy)]);
  }

  function bnCircleLabel(value, fallback = "---") {
    const raw = String(value || "").replace(/^BN/i, "").trim();
    return raw || fallback;
  }

  // ---- end of copy ----

  const list = (value) => (Array.isArray(value) ? value : []);
  const text = (value) => (value === null || value === undefined ? "" : String(value));

  // renderMealOrderColumns, without the page elements.
  function mealOrder(sy) {
    const reservationCounts = countTriple(sy?.reservationTicketed);
    const email = sy?.spml?.email;
    const emailFound = Boolean(email?.found);
    const premiumRequired = ["F", "J"].reduce((total, cabin) =>
      total + Number(email?.cabinCounts?.[cabin] || 0) + mealCountsTotal(email?.countsByCabin?.[cabin] || {}), 0);
    const premiumReservations = Number(reservationCounts[0]) + Number(reservationCounts[1]);
    const premiumHasShortage = emailFound && Number.isFinite(premiumReservations) && premiumRequired < premiumReservations;
    let shortage = false;
    const rows = ["F", "J", "Y"].map((cabin, index) => {
      const orderedMeals = emailFound ? (email.countsByCabin?.[cabin] || (cabin === "Y" ? email.counts : {}) || {}) : {};
      const pdMeals = sy?.spml?.preorderByCabin?.[cabin] || {};
      const reservation = Number(reservationCounts[index]);
      const orderedTotal = Number(email?.cabinCounts?.[cabin]) + mealCountsTotal(orderedMeals);
      let tone = "";
      if (emailFound && Number.isFinite(reservation)) {
        const under = cabin !== "Y" ? premiumHasShortage : !(orderedTotal >= reservation);
        tone = under ? "fail" : "ok";
        if (under) shortage = true;
      }
      const mismatch = !mealCountsMatch(orderedMeals, pdMeals);
      if (mismatch) shortage = true;
      return {
        cabin, tone, mismatch,
        reservation: text(reservationCounts[index]),
        ordered: emailFound ? text(email.cabinCounts?.[cabin] ?? "-") : "-",
        spml: mealCountsText(orderedMeals),
        pd: mealCountsText(pdMeals, true),
      };
    });
    return { found: emailFound, shortage, rows };
  }

  function govGroups(sy) {
    const gov = sy.govAqq || {};
    return [unresolvedDuplicatePassports(sy), gov.aqqTclBnList, gov.govDtaBnList, gov.passportExpBnList, gov.passportExpiringSoonBnList, govWrongPassportBnList(sy), gov.missingApiBnList, gov.infApiBnList];
  }

  // updateFlightFromSy + applyExceptionAcknowledgementState: one tile per dashboard key, in the
  // order of the app's design. `value` is what the web node shows; `count` is the number an
  // open issue shows on the tile.
  // All 20 tiles are always there, in the owner's order (2026-12-22), on every flight.
  const TILE_ORDER = [
    "CREW_APIS", "GD_CHECK", "MEAL_ORDER", "FSC",
    "NEXTDAY_INFO", "NET", "TKT", "INF_TKT",
    "MISSING_BAG", "CHD", "GOV", "WEBEDI",
    "DUP_NAME", "DUP_BAG", "NBRD", "WCH",
    "CCL", "CC", "INITIAL_FLIGHT", "BDT_CHG",
  ];
  const WCH_CODES = ["WCHR", "WCHS", "WCHC"];

  // The server's wchList is always empty; the codes are in the passenger records.
  const withWch = (rows) => rows
    .map((row) => ({ ...row, wch: WCH_CODES.find((code) => list(row.specialServices).includes(code)) }))
    .filter((row) => row.wch);
  // As before, the number counts passengers with a boarding number.
  function wchRows(sy = currentSy) {
    return withWch(allPassengerRecords(sy)).sort((a, b) => String(a.bn).localeCompare(String(b.bn)));
  }
  function wchRowsWithoutBn(sy = currentSy) {
    const known = new Set(allPassengerRecords(sy).map(passengerName));
    return withWch(list(sy?.seatMapRecords).filter((row) => !Number(row.bn) && !known.has(passengerName(row))));
  }

  function tiles() {
    const sy = currentSy;
    const result = [];
    const add = (key, label, status, value, count) => result.push({
      key, label, status, value: value || value === 0 ? text(value) : "----", count: count ? text(count) : "",
    });
    const saved = completedSyNodeState(sy);
    const stepTile = (key, label) => {
      const step = stepByKey(key);
      let complete = Boolean(step?.complete);
      let started = Boolean(step?.complete || step?.time);
      let time = step?.time || "----";
      if (key === "GD_CHECK" || key === "NEXTDAY_INFO") {
        // "local-client": the server has no data for this step, which is not a problem to report.
        started = Boolean((step?.searched && step?.source !== "local-client") || step?.complete || step?.time);
        time = complete ? (step?.time || (key === "GD_CHECK" ? "MATCH" : "SENT")) : (started ? (key === "GD_CHECK" ? "ISSUE" : "MISSING") : "----");
      }
      if (key === "FSC") {
        const sync = fscRateSyncInfo();
        started = Boolean(sync.rate || sync.reason || sync.error);
        complete = isFscRateSheetFilled(sync);
        time = sync.rate || "----";
      }
      if (saved[key]?.complete) {
        complete = true;
        started = true;
        time = saved[key].time || time || "DONE";
      }
      if (key === "NEXTDAY_INFO" && sending) return add(key, label, "pending", "SENDING");
      if (complete) rememberCompletedSyNode(sy, key, time);
      add(key, label, key === "FSC" ? (complete ? "done" : "pending") : normalizeStatus(complete, started && !complete ? 1 : 0), time);
    };
    const countTile = (key, label, ready, count, value) =>
      add(key, label, !ready ? "pending" : count > 0 ? "issue" : "done", ready ? value : "----", count);

    stepTile("CREW_APIS", "CREW APIS");
    stepTile("GD_CHECK", "GD CHECK");
    stepTile("FSC", "FSC");
    stepTile("NEXTDAY_INFO", "NEXTDAY INFO");
    stepTile("NET", "NET");
    countTile("MISSING_BAG", "MISSING BAG", missingBags !== null, missingBags || 0, missingBags || "CLEAR");
    // SY/BND alone has no passenger records: an empty list then means "no data", not "clear".
    const records = sy.logSource !== "sy-bnd";
    const chd = list(sy.chdList);
    countTile("CHD", "CHD LIST", records && Array.isArray(sy.chdList), chd.filter((row) => row.hasChdCode === false).length, chd.length);
    const pass = securityReviewPassBnSet(sy);
    const govCount = govGroups(sy).reduce((sum, value) => sum + unresolvedReviewedBnCount(value, pass), 0);
    countTile("GOV", "GOV/AQQ", records && Boolean(sy.govAqq), govCount, govCount);
    const webCount = unresolvedReviewedBnCount(webEdiIssueBnList(sy), pass);
    countTile("WEBEDI", "WEB/EDI/RS", records && Boolean(sy.govAqq), webCount, webCount);
    stepTile("CCL", "CCL");
    stepTile("CC", "CC");
    stepTile("INITIAL_FLIGHT", "INITIAL FLIGHT");
    stepTile("BDT_CHG", "BDT CHG");
    const meal = mealOrder(sy);
    if (meal.shortage) {
      const own = exceptionAcknowledged(mealExceptionKey(sy));
      add("MEAL_ORDER", "MEAL ORDER", own ? "done" : "issue", own ? "ACK" : "SHORTAGE");
    } else add("MEAL_ORDER", "MEAL ORDER", meal.found ? "done" : "pending", meal.found ? "READY" : "----");
    const infants = list(sy.infTicketAudit);
    const missingInfants = infants.filter((row) => !row.infantTicketNo).length;
    countTile("INF_TKT", "INF TKT", records, missingInfants, infants.length - missingInfants);
    const audit = ticketMatchAudit(sy);
    const mismatch = audit.ready ? audit.differences.reduce((sum, value) => sum + Math.abs(value), 0) : 0;
    countTile("TKT", "TKT", audit.ready, mismatch, mismatch || "MATCH");
    const nbrd = nbrdRowsWithAcknowledgements(sy);
    countTile("NBRD", "CKIN/NBRD", records, unacknowledgedNbrdCount(sy, nbrd) ? nbrd.length : 0, nbrd.length);
    for (const [key, label, rows, field] of [["DUP_BAG", "DUP BAG", duplicateBagRows(sy), "bagKey"], ["DUP_NAME", "DUP NAME", duplicateNameRows(sy), "nameKey"]]) {
      const pending = duplicateExceptionGroups(key, rows, field).filter((group) => !exceptionAcknowledged(group.key));
      const open = pending.reduce((sum, group) => sum + group.rows.length, 0);
      const value = !rows.length ? "CLEAR" : pending.length ? rows.length : "ACK";
      if (key === "DUP_NAME") add(key, label, records ? "done" : "pending", records ? value : "----", records ? rows.length : 0);
      else countTile(key, label, records, open, value);
    }
    const wch = wchRows(sy).length;
    add("WCH", "WCH", records ? "done" : "pending", records ? wch : "----", records ? wch : 0);
    return result.sort((a, b) => TILE_ORDER.indexOf(a.key) - TILE_ORDER.indexOf(b.key));
  }

  // syncCkinNbrdBnsToBoardingSheet: what the dashboard sends to the boarding list.
  function nbrdSync() {
    const sy = currentSy;
    if (!Array.isArray(sy?.bnAudit) || !sy?.boardingNbrdVersion) return null;
    const entries = new Map();
    for (const row of enrichRowsWithPassengerData(sy.bnAudit.filter(rowHasCkinNbrdIssue))) {
      const bn = String(row.bn || "").replace(/\D/g, "").padStart(4, "0");
      if (/^\d{4}$/.test(bn)) entries.set(bn, { bn, detail: ckinNbrdDetails(row).join(" | ") });
    }
    const rows = [...entries.values()];
    return {
      key: [sy.flightNo || "SY", sy.flightDate || "", rows.map((entry) => `${entry.bn}:${entry.detail}`).join(",")].join("|"),
      body: { entries: rows, replace: true, version: sy.boardingNbrdVersion || 0 },
    };
  }

  function view() {
    const sy = currentSy;
    if (!sy) return JSON.stringify({ ready: false, saved: savedText });
    const warnings = buildWarningRows(sy);
    const tileRows = tiles();
    return JSON.stringify({
      ready: true,
      kicker: `${sy.aircraftType || sy.aircraftTypeRaw || "---"} | ${sy.aircraftRegistration || "---"}`,
      flight: `${sy.flightNo || "SY"} / ${sy.flightDate || "TODAY"}`,
      gate: text(sy.gate) || "---",
      bdt: text(sy.bdt) || "----",
      etd: text(sy.ed) || "----",
      warnings: warnings.length,
      openWarnings: warnings.filter((row) => !userHasAcknowledged(row.acknowledgements)).length,
      tiles: tileRows,
      nbrdSync: nbrdSync(),
      saved: savedText,
    });
  }

  // ---- what a tile opens ----

  const stat = (label, tone = "") => ({ text: label, tone });
  const ackText = (acks, empty) => (acks.length ? `Acknowledged by ${acks.map((ack) => ack.by).filter(Boolean).join(", ")}` : empty);
  function ackBlock(key, label) {
    const acks = currentWarningAckMap[key] || [];
    return { type: "ack", key, label, note: ackText(acks, "Verify the records before acknowledging."), own: exceptionAcknowledged(key) };
  }
  const bnItems = (rows, tone) => rows.map((row, index) => ({
    label: bnCircleLabel(row.bn || row.seat, String(index + 1).padStart(3, "0")),
    tone: typeof tone === "function" ? tone(row) : tone,
  }));
  const table = (rows, columns, empty) => (rows.length
    ? { type: "table", columns: columns.map(([label]) => label), rows: rows.map((row) => columns.map(([, value]) => text(value(row) || "-"))) }
    : { type: "text", text: empty });
  const cards = (rows) => ({
    type: "cards",
    items: rows.map((row) => {
      const own = userHasAcknowledged(row.acknowledgements);
      return {
        bn: bnCircleLabel(row.bn),
        name: passengerName(row) || "Passenger",
        seat: row.seat ? `Seat ${row.seat}` : "No seat",
        lines: row.lines || [text(row.warningReason)],
        badge: text(row.warningType),
        key: text(row.warningKey),
        own,
        button: own ? "Acknowledged" : row.warningType === asvcWarningType ? "Okay" : "Acknowledge",
        note: ackText(row.acknowledgements || [], "Not acknowledged"),
      };
    }),
  });

  const panels = {
    CHD() {
      const rows = enrichRowsWithPassengerData(currentSy.chdList || []);
      const missing = rows.filter((row) => row.hasChdCode === false).length;
      return { title: "CHD List", blocks: [
        { type: "stats", items: [stat(`Total ${rows.length}`), stat(`OK ${rows.length - missing}`, "ok"), stat(`Missing CHD1/# ${missing}`, missing ? "fail" : "")] },
        rows.length ? { type: "bns", items: bnItems(rows, (row) => (row.hasChdCode === false ? "fail" : "ok")) } : { type: "text", text: "No CHD passenger found." },
      ] };
    },
    WCH() {
      const rows = wchRows();
      const waiting = wchRowsWithoutBn();
      const columns = [["BN", (row) => (Number(row.bn) ? `BN${row.bn}` : "")], ["Name", passengerName], ["Seat", (row) => row.seat], ["WCH", (row) => row.wch]];
      const blocks = [
        { type: "stats", items: [stat(`Total ${rows.length}`), ...WCH_CODES.map((code) => stat(`${code} ${rows.filter((row) => row.wch === code).length}`))] },
        table(rows, columns, "No WCH records found."),
      ];
      if (waiting.length) blocks.push({ type: "text", text: `No boarding number yet, not in the total: ${waiting.length}` }, table(waiting, columns, ""));
      return { title: "WCH", blocks };
    },
    GOV() {
      const gov = currentSy.govAqq || {};
      const groups = [
        ["Duplicate Passport", list(gov.duplicatePassports).flatMap((item) => list(item.bns))],
        ["USA TIME OUT", gov.aqqTclBnList],
        ["CHN GOV FAIL", gov.govDtaBnList],
        ["Passport Exp", gov.passportExpBnList],
        ["Passport <3 Months", gov.passportExpiringSoonBnList],
        ["Wrong Passport", govWrongPassportBnList(currentSy)],
        ["Missing API", gov.missingApiBnList],
        ["INF API", gov.infApiIssueDetails || gov.infApiBnList],
      ].map(([label, items]) => [label, list(items).map((item) => (item && typeof item === "object" ? item : { bn: item }))]);
      const blocks = [{ type: "summary", items: groups.map(([label, rows]) => {
        const pending = label === "Duplicate Passport" ? unresolvedDuplicatePassports(currentSy).reduce((sum, item) => sum + list(item.bns).length, 0) : rows.length;
        return { label, value: pending ? String(pending) : rows.length ? "Acknowledged" : "Clear", tone: pending ? "warn" : "ok" };
      }) }];
      list(gov.duplicatePassports).forEach((item) => blocks.push(ackBlock(passportExceptionKey(item), `Duplicate passport ${item.passportNo || ""} · ${list(item.bns).map((bn) => `BN${bn}`).join(", ")} · verified exception / residual INF document`)));
      groups.forEach(([label, rows]) => { if (rows.length) blocks.push({ type: "bns", title: `${label} Details`, items: bnItems(rows, "warn") }); });
      return { title: "GOV/AQQ", blocks };
    },
    WEBEDI() {
      const rows = webEdiIssueBnList(currentSy).map((bn) => ({ bn }));
      return { title: "WEB/EDI/RS", blocks: rows.length
        ? [{ type: "stats", items: [stat(`WEB/EDI/RS total: ${rows.length}`, "fail")] }, { type: "bns", items: bnItems(rows, "warn") }]
        : [{ type: "text", text: "No WEB/EDI/RS records found." }] };
    },
    NBRD() {
      const rows = nbrdRowsWithAcknowledgements().map((row) => ({ ...row, warningType: "CKIN/NBRD", lines: ckinNbrdDetails(row) }));
      return { title: "CKIN/NBRD", blocks: rows.length
        ? [{ type: "stats", items: [stat(`CKIN/NBRD total: ${rows.length}`, "fail"), stat(`Acknowledged: ${rows.filter((row) => row.acknowledgements.length).length}`, "ok")] }, cards(rows)]
        : [{ type: "text", text: "No NBRD/CKIN issue found." }] };
    },
    WARNING() {
      const rows = buildWarningRows();
      return { title: "WARNING", blocks: rows.length
        ? [{ type: "stats", items: [stat(`WARNING total: ${rows.length}`, "warn"), stat(`Acknowledged: ${rows.filter((row) => row.acknowledgements.length).length}`, "ok")] }, cards(rows)]
        : [{ type: "text", text: "No WARNING records found." }] };
    },
    DUP_BAG() {
      const rows = duplicateBagRows(currentSy);
      return { title: "Duplicate Bag Tags", blocks: [
        { type: "stats", items: [stat(`Duplicate bag rows: ${rows.length}`, "fail"), stat("Exact bag tag shared by different passengers")] },
        ...duplicateExceptionGroups("DUP_BAG", rows, "bagKey").map((group) => ackBlock(group.key, `Bag tag ${group.label}`)),
        table(rows, [["Bag Tag", (row) => row.display], ["Name", (row) => row.name], ["BN", (row) => (row.bn ? `BN${row.bn}` : "")], ["Destination", (row) => row.destination]], "No duplicate bag tags found."),
      ] };
    },
    DUP_NAME() {
      const rows = duplicateNameRows(currentSy);
      return { title: "Duplicate Names", blocks: [
        { type: "stats", items: [stat(`Duplicate/similar name rows: ${rows.length}`, "fail"), stat("Titles like MR/MS/MRS are ignored")] },
        table(rows, [["Name", passengerName], ["Passport", (row) => row.passportNo], ["BN", (row) => (row.bn ? `BN${row.bn}` : "")], ["Seat", (row) => row.seat], ["TKNE", (row) => row.ticketNo || row.ticketNumber], ["Bag Tag", (row) => row.bagtag], ["Destination", (row) => row.bagDestination]], "No duplicate or highly similar names found."),
      ] };
    },
    MEAL_ORDER() {
      const meal = mealOrder(currentSy);
      const blocks = [{ type: "meal", date: formatMealFlightDate(currentSy.flightDate), meals: meal.rows }];
      if (!meal.found) blocks.push({ type: "text", text: text(currentSy.spml?.email?.reason || "No meal order received yet.") });
      if (meal.shortage) blocks.unshift(ackBlock(mealExceptionKey(currentSy), "Meal difference checked (e.g. passenger offloaded)"));
      return { title: "Meal Order", blocks };
    },
    FSC() {
      const sync = fscRateSyncInfo();
      const filled = isFscRateSheetFilled(sync);
      return { title: "FSC", blocks: [{ type: "rows", rows: [
        ["Rate", text(sync.rate || "Not found")],
        ["Sheet", filled ? "Filled in sheet" : "Not filled in sheet"],
        ["Cell", sync.sheetTitle && sync.cell ? `${sync.sheetTitle}!${sync.cell}` : text(sync.cell || "I8")],
      ] }, { type: "text", text: text(sync.error || sync.reason || (filled ? "Ready" : "Waiting for today's FSC rate")) }] };
    },
    INF_TKT() {
      const rows = list(currentSy.infTicketAudit);
      return { title: "INF TKT", blocks: rows.length ? rows.map((row) => ({ type: "rows", rows: [
        ["Adult", text(row.adultName || "Adult name unavailable")],
        ["Adult ticket", text(row.adultTicketNo || "Missing")],
        ["Infant ticket", text(row.infantTicketNo || "MISSING — added to WARNING")],
      ] })) : [{ type: "text", text: "No infant passenger record found." }] };
    },
    TKT() {
      const audit = ticketMatchAudit();
      if (!audit.ready) return { title: "TKT", blocks: [{ type: "text", text: "Waiting for both C and CET check-in totals." }] };
      const triple = (values) => values.map((value) => String(value).padStart(3, "0")).join(" / ");
      return { title: "TKT", blocks: [{ type: "rows", rows: [
        ["C check-in", triple(audit.checkedIn)],
        ["CET ticketed", triple(audit.ticketed)],
        ["Unticketed INAD added", triple(audit.inad)],
        ["Adjusted CET", triple(audit.adjustedTicketed)],
        ["Result", audit.match ? "MATCH" : `MISMATCH (${triple(audit.differences)})`],
      ] }] };
    },
  };

  function stepPanel(key) {
    const tile = tiles().find((item) => item.key === key);
    const label = tile?.label || key;
    const step = stepByKey(key);
    const time = key === "NEXTDAY_INFO" && sending ? "SENDING" : step?.time || tile?.value || "----";
    const entered = time !== "----";
    const done = tile?.status === "done";
    const blocks = [
      { type: "rows", rows: [["Time", entered ? text(time) : "Not entered"], ["Status", key === "GD_CHECK" && tile?.status !== "pending" ? (done ? "Matched" : "Not matched") : (done ? "Complete" : "Not complete")]] },
      { type: "text", text: text(step?.tooltip || (entered ? `${label} entered at ${time}` : `${label} not entered`)) },
    ];
    if (step?.detailText) blocks.push({ type: "text", text: text(step.detailText) });
    return { title: label, blocks };
  }

  function nextDayFailed(message) {
    sending = false;
    const step = stepByKey("NEXTDAY_INFO");
    if (step) Object.assign(step, { complete: false, searched: true, reason: message, tooltip: message });
    return message;
  }

  return {
    reset(query, saved) {
      currentSy = null;
      currentWarningAckMap = {};
      missingBags = null;
      sending = false;
      lastSignature = "";
      activeSyQuery = query;
      savedText = saved || "{}";
    },
    reviewer: () => currentUserName(),
    setUser(name) { userName = name || userName; },
    // Takes a /search or /dashboard-snapshot answer: "changed", "same", or "error:" and why.
    load(json) {
      const data = JSON.parse(json);
      if (!data?.sy) return "error:" + text(data?.error || "No SY payload returned.");
      currentSy = data.sy;
      // The bag rules expect a tag list on every passenger.
      [...list(currentSy.seatMapRecords), ...list(currentSy.bnAudit).flatMap((row) => [row, row?.passengerRecord])].forEach((row) => {
        if (row && typeof row === "object" && !(row.bagtags || row.bagTags || row.bags)) row.bagtags = [];
      });
      const signature = syRenderSignature(currentSy);
      const changed = signature !== lastSignature;
      lastSignature = signature;
      return changed ? "changed" : "same";
    },
    setAcknowledgements(json) { currentWarningAckMap = JSON.parse(json)?.acknowledgements || {}; },
    acknowledged(key, json) { currentWarningAckMap[key] = JSON.parse(json)?.acknowledgements || currentWarningAckMap[key] || []; },
    // refreshMissingBagNode: one row per bag tag, handled reports first, then the newest.
    setMissingBags(json) {
      const unique = new Map();
      list(JSON.parse(json)?.rows).forEach((row) => {
        const tag = text(row.bagTag).trim().toUpperCase();
        if (!tag) return;
        const current = unique.get(tag);
        const processed = Boolean(row.acknowledgedAt || row.caseCreatedAt);
        const currentProcessed = Boolean(current?.acknowledgedAt || current?.caseCreatedAt);
        const rowDate = Date.parse(row.sourceEmailDate) || 0;
        const currentDate = Date.parse(current?.sourceEmailDate) || 0;
        if (!current || (processed && !currentProcessed) || (processed === currentProcessed && rowDate > currentDate)) unique.set(tag, row);
      });
      missingBags = [...unique.values()].filter((row) => !row.acknowledgedAt && !row.caseCreatedAt).length;
    },
    nextDayStarted() {
      sending = true;
      const step = stepByKey("NEXTDAY_INFO");
      if (step) Object.assign(step, { complete: false, searched: true, time: "", reason: "", details: {}, detailText: "", tooltip: "NEXTDAY INFO sending email..." });
      forgetCompletedSyNode(currentSy, "NEXTDAY_INFO");
    },
    nextDayFailed,
    // The /nextday-info/send answer. Returns "" when it was delivered, else what failed.
    nextDayFinished(json) {
      const data = JSON.parse(json);
      if (!data?.ok) {
        const failures = [data?.emailError && `Email: ${data.emailError}`, data?.discordError && `Discord: ${data.discordError}`].filter(Boolean);
        return nextDayFailed(failures.join("; ") || text(data?.error) || "NEXTDAY INFO delivery failed.");
      }
      sending = false;
      currentSy.crewApis = currentSy.crewApis || {};
      currentSy.crewApis.steps = currentSy.crewApis.steps || [];
      if (!stepByKey("NEXTDAY_INFO")) currentSy.crewApis.steps.push({ key: "nextDayInfo", label: "NEXTDAY INFO" });
      const step = Object.assign(stepByKey("NEXTDAY_INFO"), data.step || {});
      Object.assign(step, { complete: true, searched: true, time: step.time || text(data.sentAt).slice(11, 19) || "SENT" });
      return "";
    },
    view,
    panel(key) { return currentSy ? JSON.stringify((panels[key] || (() => stepPanel(key)))()) : ""; },
  };
})();
