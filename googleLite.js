// Light stand-in for require("googleapis"): the full package loads ~300 Google APIs
// (about 90 MB of memory). This app only uses auth, Drive, Sheets and Gmail.
const { AuthPlus } = require("googleapis-common");
const load = (name) => (options) => require("googleapis/build/src/apis/" + name)[name](options);
const google = { auth: new AuthPlus(), drive: load("drive"), sheets: load("sheets"), gmail: load("gmail") };
module.exports = { google };
