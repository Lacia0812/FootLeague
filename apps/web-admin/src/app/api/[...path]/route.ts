import { NextRequest } from 'next/server';
async function forward(request: NextRequest, context: { params: Promise<{ path: string[] }> }) {
  const { path } = await context.params;
  if (!['public','competitions','auth','me','health'].includes(path[0])) return new Response(null,{status:404});
  const url = new URL(path.map(encodeURIComponent).join('/') + request.nextUrl.search,
    (process.env.FOOTLEAGUE_API_URL ?? 'http://127.0.0.1:5080') + '/');
  try {
    const upstream = await fetch(url, {method:request.method,cache:'no-store',signal:AbortSignal.timeout(15000),
      headers:{'Content-Type':'application/json', ...(request.headers.get('authorization') ? {Authorization:request.headers.get('authorization')!} : {})},
      body:request.method==='POST'?await request.text():undefined});
    return new Response(await upstream.text(),{status:upstream.status,headers:{'Content-Type':'application/json','Cache-Control':'no-store'}});
  } catch { return Response.json({title:'Không kết nối được máy chủ FootLeague. Hãy thử lại.'},{status:502}); }
}
export const GET = forward;
export const POST = forward;
