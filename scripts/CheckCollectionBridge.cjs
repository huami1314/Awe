// SPDX-License-Identifier: GPL-3.0-only
// Exercise the actual embedded collection page script and mapper with offline fixtures.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const base = path.join(__dirname, '../Packages/AweCore/Sources/AweCore/Bridge');
const bridge = fs.readFileSync(path.join(base, 'DouyinBridge.swift'), 'utf8');
const lists = fs.readFileSync(path.join(base, 'DouyinBridge+Lists.swift'), 'utf8');
function raw(name, source, prefix = '') {
    const marker = name + ' = ' + prefix + '#"""';
    const start = source.indexOf(marker);
    assert(start >= 0, marker);
    const content = start + marker.length;
    const end = source.indexOf('"""#', content);
    assert(end > content, name);
    return source.slice(content, end);
}
const requestJS = raw('requestJS', bridge);
const start = requestJS.indexOf('const base =');
assert(start >= 0);
const mapper = requestJS.slice(start);
const pageJS = raw('listTail', lists) + raw('episodeJS', lists, 'listTail + ');
const AsyncFunction = Object.getPrototypeOf(async function(){}).constructor;
const run = new AsyncFunction('req', 'mixKey', 'cursor', mapper + pageJS);
const mix = '9007199254740993901';
const first = '9007199254740993001', second = '9007199254740993002', third = '9007199254740993003';
const video = (id, m = {mix_id: mix, mix_name: 'series'}) => ({aweme_id:id, video:{}, mix_info:m});
async function page(cursor, data, status = 200) {
    const req = async (method, url) => {
        assert.equal(method, 'GET');
        const parsed = new URL(url, 'https://www.douyin.com');
        assert.equal(parsed.pathname, '/aweme/v1/web/mix/aweme/');
        assert.equal(parsed.searchParams.get('mix_id'), mix);
        assert.equal(parsed.searchParams.get('cursor'), String(cursor));
        assert.equal(parsed.searchParams.get('count'), '15');
        return {s:status, t: typeof data === 'string' ? data : JSON.stringify(data)};
    };
    return JSON.parse(await run(req, mix, String(cursor)));
}
(async () => {
    // Filtered rows still advance the raw offset. Do not sort by ID or round 19-digit string IDs.
    const p1 = await page(0, {status_code:0, aweme_list:[video(second), null, {...video(first), is_ads:1},video(first)],has_more:1});
    assert.deepEqual(p1.items.map(x => x.id), [second,first]);
    assert.equal(p1.cursor,'4'); assert.equal(p1.hasMore,true);
    assert.equal(p1.items[0].mixID,mix);
    const p2 = await page(p1.cursor,{status_code:0,aweme_list:[video(first),video(third)],has_more:0});
    assert.deepEqual(p2.items.map(x=>x.id),[first,third]);
    assert.equal(p2.cursor,'6'); assert.equal(p2.hasMore,false);
    // A raw page consisting only of ads still advances.
    const filtered = await page(6,{status_code:0,aweme_list:[{...video(first),is_ads:1}],has_more:'1'});
    assert.deepEqual(filtered.items,[]); assert.equal(filtered.cursor,'7'); assert.equal(filtered.hasMore,true);
    const empty = await page(7,{status_code:0,aweme_list:[],has_more:1});
    assert.equal(empty.hasMore,false); assert.equal(empty.cursor,'7');
    const malformed = await page(0,'<!doctype html>');
    assert.equal(malformed.code,-1); assert.equal(malformed.hasMore,false);
    const blocked = await page(0,{status_code:2483,status_msg:'need login'});
    assert.equal(blocked.code,2483); assert.equal(blocked.hasMore,false);
    const httpError = await page(0,{},429);
    assert.equal(httpError.status,429);
    // Exact string identifier takes precedence; unsafe numeric-only IDs must not open a different series.
    const ids = await page(0,{status_code:0,aweme_list:[
        video(first,{mix_id:9007199254740993,mix_id_str:mix}),
        video(second,{mix_id:9007199254740993}),
        video(third,{mix_id:12345})
    ],has_more:0});
    assert.deepEqual(ids.items.map(x=>x.mixID),[mix,null,'12345']);
    console.log('Collection bridge checks passed: page order, offset, filtering, end/error, ID precision');
})().catch(error => { console.error(error); process.exitCode=1; });