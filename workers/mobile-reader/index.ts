import {createHmac, timingSafeEqual} from 'node:crypto';

const periods: Record<string, number> = {today: 0, day: 1, week: 7, fortnight: 15, month: 30, halfYear: 180};
const reply = (value: unknown, status = 200) => Response.json(value, {status, headers: {'Cache-Control':'no-store'}});
const pageSize = 20;

function isoTimestamp(value: string | null) {
  if (!value) return null;
  const time = Date.parse(value);
  return Number.isFinite(time) && new Date(time).toISOString() === value ? time : null;
}

async function visits(url: URL, request: Request, env: {DB: D1Database; VISITS_KEY?: string}) {
  const auth = request.headers.get('Authorization') ?? '';
  const key = env.VISITS_KEY;
  if (!key) return reply({error:'明细服务尚未配置'},503);
  const encoder = new TextEncoder();
  const actualBytes = encoder.encode(auth), expectedBytes = encoder.encode('Bearer ' + key);
  if (actualBytes.length !== expectedBytes.length || !timingSafeEqual(actualBytes, expectedBytes)) {
    return reply({error:'需要访问密钥'},401);
  }
  const {searchParams} = url;
  const from = searchParams.get('from'), to = searchParams.get('to');
  const start = isoTimestamp(from), end = isoTimestamp(to);
  const page = Number(searchParams.get('page') ?? '1');
  if (start === null || end === null || start >= end || end > Date.now() ||
      end - start > 180 * 86400000 || !Number.isSafeInteger(page) || page < 1 || page > 100_000) {
    return reply({error:'无效的时段或页码'},400);
  }
  try {
    const {results} = await env.DB.prepare(
      `SELECT id, viewed_at AS time, slug, country, city, language, device, ip_prefix AS ipPrefix, visitor_id
       FROM visits WHERE viewed_at >= ?1 AND viewed_at < ?2
       ORDER BY viewed_at DESC, id DESC LIMIT ?3 OFFSET ?4`
    ).bind(from, to, pageSize + 1, (page - 1) * pageSize)
      .all<{visitor_id: string | null}>();
    const items = results.slice(0, pageSize).map(({visitor_id, ...row}) => ({
      ...row,
      visitor: visitor_id
        ? createHmac('sha256', key).update(visitor_id).digest('hex').slice(0, 10)
        : null
    }));
    return reply({items, hasMore: results.length > pageSize});
  } catch {
    return reply({error:'访问明细暂时不可用'},503);
  }
}

export default {
  async fetch(request: Request, env: {DB: D1Database; VISITS_KEY?: string}) {
    if(request.method !== 'GET') return reply({error:'Method not allowed'},405);
    const url = new URL(request.url);
    if(url.pathname === '/api/mobile/visits') return visits(url, request, env);
    const period = url.searchParams.get('period') || 'week';
    if(url.pathname !== '/api/mobile/overview' || !Object.hasOwn(periods,period)) return reply({error:'Invalid request'},400);
    const now = new Date(), end = now.toISOString();
    const midnight = Math.floor((now.getTime()+28800000)/86400000)*86400000-28800000;
    const since = new Date(period==='today'?midnight:now.getTime()-periods[period]*86400000).toISOString();
    const bucket = periods[period]<=1?3600:period==='week'?21600:86400;
    const where = 'viewed_at >= ?1 AND viewed_at < ?2';
    const queries = [
      `SELECT COUNT(*) views,COUNT(DISTINCT NULLIF(visitor_id,'')) visitors FROM visits WHERE ${where}`,
      `SELECT (CAST(strftime('%s',viewed_at) AS INTEGER)+28800)/${bucket} bucket,COUNT(*) views,COUNT(DISTINCT NULLIF(visitor_id,'')) visitors FROM visits WHERE ${where} GROUP BY 1 ORDER BY 1`,
      ...['country','city','language','slug'].map(key=>`SELECT ${key} name,COUNT(*) count FROM visits WHERE ${where} GROUP BY 1 ORDER BY 2 DESC LIMIT 10`)
    ];
    try {
      const result = await env.DB.batch(queries.map(sql=>env.DB.prepare(sql).bind(since,end)));
      const counts = new Map(result[1].results.map((r:any)=>[Number(r.bucket),r]));
      const series = [];
      for(let n=Math.floor((Date.parse(since)/1000+28800)/bucket);n<=Math.floor((now.getTime()/1000+28800)/bucket);n++){
        const row:any=counts.get(n);
        series.push({time:new Date((n*bucket-28800)*1000).toISOString(),views:row?.views||0,visitors:row?.visitors||0});
      }
      const ranks=(i:number)=>result[i].results.map((r:any)=>({name:r.name||'未知',count:r.count}));
      return reply({generatedAt:end,windowStart:since,period,views:Number((result[0].results[0] as any)?.views||0),visitors:Number((result[0].results[0] as any)?.visitors||0),series,countries:ranks(2),cities:ranks(3),languages:ranks(4),posts:ranks(5)});
    } catch { return reply({error:'统计暂时不可用'},503); }
  }
};
