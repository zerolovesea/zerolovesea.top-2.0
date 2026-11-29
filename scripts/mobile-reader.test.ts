import {test,expect} from 'bun:test';
import {Database} from 'bun:sqlite';
import worker from '../workers/mobile-reader';
test('mobile API allows anonymous read, rejects mutation, aggregates real rows and fills gaps',async()=>{
 const db=new Database(':memory:');
 db.run('CREATE TABLE visits(viewed_at TEXT,visitor_id TEXT,country TEXT,city TEXT,language TEXT,slug TEXT)');
 const now=new Date().toISOString();
 for(const id of ['one','one','two']) db.run('INSERT INTO visits VALUES (?,?,?,?,?,?)',[now,id,'CN','Nanjing','zh-CN','post']);
 const env:any={DB:{
  prepare:(sql:string)=>({bind:(...args:any[])=>({sql,args})}),
  batch:async(statements:any[])=>statements.map(s=>({results:db.query(s.sql).all(...s.args)}))
 }};
 const request=(path='/api/mobile/overview?period=week',method='GET')=>worker.fetch(new Request('https://example.com'+path,{method}),env);
 try {
  expect((await request()).status).toBe(200);
  expect((await request(undefined,'POST')).status).toBe(405);
  expect((await request('/api/mobile/overview?period=invalid')).status).toBe(400);
  expect((await request('/api/mobile/overview?period=constructor')).status).toBe(400);
  const result=await (await request()).json();
  expect(result.views).toBe(3);expect(result.visitors).toBe(2);
  expect(result.series.reduce((n:number,r:any)=>n+r.views,0)).toBe(3);
  expect(result.series.some((r:any)=>r.views===0)).toBe(true);
  expect(result.countries[0]).toEqual({name:'CN',count:3});
  expect(JSON.stringify(result)).not.toContain('visitor_id');
  expect(JSON.stringify(result)).not.toContain('test-only-token');
 }finally {db.close();}
});

test('private visit pages match an exact chart window and keep visitor IDs private', async () => {
 const db = new Database(':memory:');
 db.exec(await Bun.file('workers/view-counter/schema.sql').text());
 const start = '2026-01-10T08:00:00.000Z';
 const end = '2026-01-10T09:00:00.000Z';
 const insert = db.query('INSERT INTO visits(slug, viewed_at, visitor_id, country, city, language, device, ip_prefix) VALUES (?, ?, ?, ?, ?, ?, ?, ?)');
 for (let i = 0; i < 21; i++) insert.run('post', start, 'private-visitor-id', 'CN', 'Nanjing', 'zh-CN', 'mobile', '192.0.2.0/24');
 insert.run('excluded', end, null, null, null, null, null, null);
 insert.run('older', '2026-01-10T07:59:59.999Z', null, null, null, null, null, null);
 const env = {
  VISITS_KEY: 'test-key',
  DB: {prepare: (sql: string) => ({
   bind: (...args: [string, string, number, number]) => ({all: async () => ({results: db.query(sql).all(...args)})})
  })} as unknown as D1Database
 };
 const query = new URLSearchParams({from: start, to: end});
 const request = (key?: string) => worker.fetch(new Request('https://example.com/api/mobile/visits?' + query, {
  headers: key ? {Authorization: 'Bearer ' + key} : {}
 }), env);
 try {
  expect((await request()).status).toBe(401);
  expect((await request('bad-key!')).status).toBe(401);
  const response = await request('test-key');
  expect(response.headers.get('Cache-Control')).toBe('no-store');
  const first = await response.json();
  expect(first.items).toHaveLength(20);
  expect(first.items[0]).toMatchObject({id: 21, time: start, slug: 'post', country: 'CN', device: 'mobile', ipPrefix: '192.0.2.0/24'});
  expect(first.hasMore).toBeTrue();
  expect(first.items[0].visitor).toMatch(/^[a-f0-9]{10}$/);
  expect(JSON.stringify(first)).not.toContain('private-visitor-id');
  query.set('page', '2');
  const second = await (await request('test-key')).json();
  expect(second.items).toHaveLength(1);
  expect(second.items[0]).toMatchObject({id: 1, visitor: first.items[0].visitor});
  expect(second.hasMore).toBeFalse();
  query.set('to', start);
  expect((await request('test-key')).status).toBe(400);
 } finally {db.close();}
});
