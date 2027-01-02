// SPDX-License-Identifier: GPL-3.0-only
// Offline fixtures exercise the actual embedded search scripts; no network/login.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const file = name => fs.readFileSync(path.join(__dirname, "../Packages/AweCore/Sources/AweCore/Bridge", name), "utf8");
const bridge = file("DouyinBridge.swift"), search = file("DouyinBridge+Search.swift"), lists = file("DouyinBridge+Lists.swift");
function raw(source, name) {
  const at = source.indexOf("let " + name + " = ");
  const start = source.indexOf('#"""', at) + 4, end = source.indexOf('"""#', start);
  assert(at >= 0 && end >= start, name);
  return source.slice(start, end);
}
const start = bridge.indexOf("const parse = t =>", bridge.indexOf('static let requestJS = #"""'));
const end = bridge.indexOf('"""#', start);
assert(start >= 0 && end > start);
const prelude = bridge.slice(start, end);
const userMap = raw(search, "searchUserMap"), pack = raw(lists, "listTail");
const scripts = {
  all: userMap + raw(search, "searchGeneralJS"),
  users: userMap + raw(search, "searchUserJS"),
  works: pack + raw(lists, "searchJS")
};
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
const query = "我的 2026再见啦";
const postA = {aweme_id: "7725045107292532453", desc: "相关作品", video: {}};
const postB = {aweme_id: "7722057894321092581", desc: query, video: {}};
const photo = {aweme_id: "7732222222222222222", desc: "照片", images: [{}]};
const ad = {aweme_id: "7742222222222222222", desc: "广告", video: {}, is_ads: true};
const author = {nickname: "相关", sec_uid: "matches", unique_id: "hello"};
const other = {nickname: "达人", sec_uid: "other", short_id: 12345};
const userCard = {type: 4, user_list: [{user_info: author}, {user_info: other}, {user_info: {nickname: "无身份"}}, null]};
const web = {
  status_code: 0, cursor: 20, has_more: 1,
  log_pb: {impr_id: "search-id-long-123"},
  data: [{type: 1, aweme_info: postA}, userCard, {type: 1, aweme_info: postB},
    {type: 9, aweme: photo}, {type: 1, aweme_info: ad},
    {type: 1, aweme_info: postB, is_ads: true},
    {type: 1, aweme_info: {desc: "无ID", video: {}}},
    {type: 1, aweme_info: {aweme_id: 1.5, desc: "非整数ID", video: {}}},
    {type: 4, user_list: "malformed"}, null],
  guide_search_words: [{word: query + "文案"}, {word: query + "文案"}, {word:""}, null]
};
async function run(scope, response, cursor = "0", status = 200) {
  let called;
  const req = async (method, url) => {
    assert.equal(method, "GET");
    assert.equal(called, undefined, "one request per scope/page");
    called = new URL("https://www.douyin.com" + url);
    return {s: status, t: typeof response === "string" ? response : JSON.stringify(response), h: ""};
  };
  const fn = new AsyncFunction("req", "base", "kw", "cursor", prelude + scripts[scope]);
  const result = JSON.parse(await fn(req, {}, query, cursor));
  assert.equal(called.searchParams.get("keyword"), query);
  assert.equal(called.searchParams.get("query_correct_type"), "1");
  return {result, called};
}
(async () => {
  let {result, called} = await run("all", web);
  assert.equal(called.pathname, "/aweme/v1/web/general/search/single/");
  assert.equal(called.searchParams.get("search_channel"), "aweme_general");
  assert.deepEqual(result.items.map(x => x.id), [postA.aweme_id, postB.aweme_id, photo.aweme_id], "preserve server order; exclude ads/invalid IDs");
  assert.deepEqual(result.users.map(x => x.secUid), ["matches", "other"]);
  assert.equal(result.users[1].uniqueId, "12345");
  assert.deepEqual(result.guide, [query + "文案"]);
  assert.equal(result.cursor, "20|search-id-long-123");
  assert.equal(result.hasMore, true);

  ({result, called} = await run("all", {...web, cursor: 30}, "20|search-id-long-123"));
  assert.equal(called.searchParams.get("offset"), "20");
  assert.equal(called.searchParams.get("search_id"), "search-id-long-123");
  assert.equal(result.cursor, "30|search-id-long-123");

  // 直接传原始响应，避免测试代码先把长 ID 转成 JS Number 而丢失精度。
  const raw = '{"status_code":0,"data":[{"aweme_info":{"aweme_id":7725045107292532453,"video":{}}},{"aweme_info":{"aweme_id":7.725045107292532e18,"video":{}}}]}';
  ({result} = await run("all", raw));
  assert.deepEqual(result.items.map(x => x.id), [postA.aweme_id], "preserve long integer IDs and reject unsafe floating-point IDs");
  assert.equal(result.items[0].exactWorkID, true);

  // Mixed pages may contain only related users but still have an advancing cursor.
  ({result} = await run("all", {...web, data: [userCard]}));
  assert.equal(result.items.length, 0);
  assert.equal(result.hasMore, true);
  ({result} = await run("all", web, "20|search-id-long-123"));
  assert.equal(result.hasMore, false, "same offset must terminate");

  ({result, called} = await run("users", {...web, user_list: userCard.user_list}));
  assert.equal(called.pathname, "/aweme/v1/web/discover/search/");
  assert.equal(called.searchParams.get("search_channel"), "aweme_user_web");
  assert.deepEqual(result.items.map(x => x.secUid), ["matches", "other"]);
  ({result} = await run("users", {...web, user_list: []}, "20|search-id-long-123"));
  assert.equal(result.hasMore, false);
  ({result, called} = await run("works", {...web, data:[{aweme_info:postA},{aweme:postB}]}));
  assert.equal(called.pathname, "/aweme/v1/web/search/item/");
  assert.equal(called.searchParams.get("search_channel"), "aweme_video_web");
  assert.deepEqual(result.items.map(x => x.id), [postA.aweme_id, postB.aweme_id]);

  ({result} = await run("all", {status_code:2483,status_msg:"请先登录"}));
  assert.equal(result.code, 2483);
  assert.equal(result.hasMore, false);
  ({result} = await run("all", {status_code:0,search_nil_info:{search_nil_type:"verify_check"}}));
  assert.equal(result.diag.nil, "verify_check");
  ({result} = await run("all", "not json",  "0", 503));
  assert.equal(result.status, 503);
  assert.equal(result.hasMore, false);
  ({result} = await run("all", "not json"));
  assert.equal(result.code, -1, "invalid HTTP 200 payload must not become a successful empty page");
  assert.equal(result.hasMore, false);
  ({result} = await run("all", {...web, cursor: null}, "20|search-id-long-123"));
  assert.equal(result.hasMore, false, "missing offset must not restart pagination");
  console.log("Search bridge fixtures passed: three independent scopes, server ranking, mixed cards, identities, guides, pagination and error statuses.");
})().catch(e => { console.error(e); process.exitCode = 1; });