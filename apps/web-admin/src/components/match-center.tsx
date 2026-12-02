"use client";
import {useEffect,useState} from 'react';
import Link from 'next/link';
import {Button} from '@astryxdesign/core/Button';
import {api,ApiFailure} from './http';

type Event={id:string;type:string;minute:number;playerId:string;relatedPlayerId?:string|null;goalEventId?:string|null};
type Document={homeLineup:string[];awayLineup:string[];events:Event[]};
type Player={id:string;teamId:string;fullName:string};
type Center={id:string;competitionId:string;homeId:string;awayId:string;homeName:string;awayName:string;refereeId:string|null;
 canAssign:boolean;canEdit:boolean;canSubmit:boolean;canConfirm:boolean;canReturn:boolean;
 report:null|{status:string;version:number;document:Document;score:{home:number;away:number};returnReason?:string;confirmedAt?:string};
 officialResult:{home:number;away:number}|null;players:Player[];
 statistics?:{playerId:string;fullName:string;goals:number;ownGoals:number;assists:number;yellowCards:number;redCards:number}[];
 history:{kind:string;actorName:string;at:string;reason?:string;snapshot:{previousResult?:{homeScore:number;awayScore:number}}}[]};
const kinds:Record<string,string>={GOAL:'Bàn thắng',OWN_GOAL:'Phản lưới',ASSIST:'Kiến tạo',YELLOW:'Thẻ vàng',RED:'Thẻ đỏ',SUBSTITUTION:'Thay người'};
const states:Record<string,string>={DRAFT:'Nháp',PENDING:'Chờ BTC xác nhận',CONFIRMED:'Đã xác nhận'};
export const centerPath=(league:string,fixture:string)=>`/giai/${league}/bien-ban/${fixture}`;
export function AssignedMatches(){
 const [rows,setRows]=useState<{id:string;competitionId:string;competitionName:string;homeName:string;awayName:string;status:string}[]>([]),[error,setError]=useState('');
 const load=()=>api<typeof rows>('/me/matches').then(setRows).catch(e=>setError(e.message));
 useEffect(()=>{const timer=setTimeout(()=>{api<typeof rows>('/me/matches').then(setRows).catch(e=>setError(e.message));},0);return()=>clearTimeout(timer);},[]);
 return <section className="panel"><h2>Trận được phân công</h2>{error&&<p role="alert">{error}</p>}{!rows.length&&<p>Chưa có trận được phân công.</p>}
 {rows.map(r=><Link className="private-link" key={r.id} href={centerPath(r.competitionId,r.id)}>{r.homeName} — {r.awayName}<small>{r.competitionName} · {states[r.status]}</small></Link>)}<Button label="Tải lại phân công" onClick={()=>void load()}/></section>;
}
export function MatchCenter({league,fixture}:{league:string;fixture:string}){
 const path=`/competitions/${league}/schedule/${fixture}/center`;
 const [data,setData]=useState<Center|null>(null),[doc,setDoc]=useState<Document>({homeLineup:[],awayLineup:[],events:[]}),[error,setError]=useState(''),[busy,setBusy]=useState(false);
 const [refs,setRefs]=useState<{id:string;name:string;email:string}[]>([]),[referee,setReferee]=useState(''),[reason,setReason]=useState('');
 const accept=(d:Center)=>{setData(d);setDoc(d.report?.document??{homeLineup:[],awayLineup:[],events:[]});};
 const load=async()=>{try{const d=await api<Center>(path);accept(d);setError('');if(d.canAssign)setRefs(await api<typeof refs>(`/competitions/${league}/referees`));}catch(e){setError((e as Error).message);}};
 useEffect(()=>{let active=true;const timer=setTimeout(()=>{api<Center>(path).then(async d=>{if(!active)return;accept(d);if(d.canAssign)setRefs(await api<typeof refs>(`/competitions/${league}/referees`));}).catch(e=>{if(active)setError(e.message);});},0);return()=>{active=false;clearTimeout(timer);};},[path,league]);
 async function action(kind:string){if(!data||busy)return;setBusy(true);setError('');try{
   const d=kind==='assign'?await api<Center>(`/competitions/${league}/schedule/${fixture}/referee`,{refereeId:referee}):await api<Center>(`${path}/${kind}`,{version:data.report?.version,document:doc,reason});accept(d);
 }catch(e){const f=e as ApiFailure;setError([f.message,...Object.values(f.fields??{})].join(' '));}finally{setBusy(false);}}
 if(!data)return <section className="panel"><h1>Match Center</h1><p>{error||'Đang tải biên bản…'}</p><Button label="Thử lại" onClick={()=>void load()}/></section>;
 const edit=data.canEdit&&!busy,selected=[...doc.homeLineup,...doc.awayLineup];
 const players=data.players.filter(p=>selected.includes(p.id));
 const patch=(id:string,v:Partial<Event>)=>setDoc({...doc,events:doc.events.map(e=>e.id===id?{...e,...v}:e)});
 return <><header className="league-hero"><p className="eyebrow">MATCH CENTER · LEAGUE</p><h1>{data.homeName} — {data.awayName}</h1>
 <p>{data.report?states[data.report.status]:'Chưa phân công trọng tài'} · Kết quả chính thức: {data.officialResult?`${data.officialResult.home}–${data.officialResult.away}`:'Chưa có kết quả'}</p></header>
 {error&&<p role="alert" className="error">{error}</p>}
 {data.canAssign&&<section className="panel"><h2>Phân công trọng tài</h2><label>Trọng tài<select aria-label="Trọng tài" value={referee} onChange={e=>setReferee(e.target.value)}><option value="">Chọn trọng tài</option>{refs.map(r=><option key={r.id} value={r.id}>{r.name} · {r.email}</option>)}</select></label>{!refs.length&&<p>Chưa có tài khoản trọng tài được cấp quyền của giải.</p>}<Button label="Phân công" isDisabled={!referee||busy} onClick={()=>void action('assign')}/></section>}
 {data.report&&<><section className="panel"><h2>Biên bản · {states[data.report.status]}</h2><p>Tỷ số từ sự kiện: <strong>{data.report.score.home}–{data.report.score.away}</strong>. Chỉ cập nhật kết quả khi BTC xác nhận.</p>
 {data.report.returnReason&&<p role="note">Lý do trả lại: {data.report.returnReason}</p>}
 <section className="two-columns">{([['homeLineup',data.homeId,data.homeName],['awayLineup',data.awayId,data.awayName]] as const).map(([key,id,name])=><fieldset key={key}><legend>Danh sách thi đấu · {name}</legend>{data.players.filter(p=>p.teamId===id).map(p=><label key={p.id}><input type="checkbox" checked={doc[key].includes(p.id)} disabled={!edit} onChange={e=>setDoc({...doc,[key]:e.target.checked?[...doc[key],p.id]:doc[key].filter(id=>id!==p.id)})}/>{p.fullName}</label>)}</fieldset>)}</section></section>
 <section className="panel"><h2>Sự kiện trận đấu</h2>{doc.events.map((e,i)=><fieldset key={e.id}><legend>Sự kiện {i+1}</legend><section className="two-columns">
 <label>Loại sự kiện<select aria-label="Loại sự kiện" disabled={!edit} value={e.type} onChange={v=>patch(e.id,{type:v.target.value,goalEventId:null,relatedPlayerId:null})}>{Object.entries(kinds).map(([k,n])=><option value={k} key={k}>{n}</option>)}</select></label>
 <label>Phút<input type="number" min="0" max="180" disabled={!edit} value={e.minute} onChange={v=>patch(e.id,{minute:Number(v.target.value)})}/></label>
 <label>Cầu thủ<select aria-label="Cầu thủ" disabled={!edit} value={e.playerId} onChange={v=>patch(e.id,{playerId:v.target.value})}><option value="">Chọn cầu thủ</option>{players.map(p=><option value={p.id} key={p.id}>{p.fullName} · {p.teamId===data.homeId?data.homeName:data.awayName}</option>)}</select></label>
 {e.type==='ASSIST'&&<label>Bàn được kiến tạo<select aria-label="Bàn được kiến tạo" disabled={!edit} value={e.goalEventId??''} onChange={v=>patch(e.id,{goalEventId:v.target.value})}><option value="">Chọn bàn thắng</option>{doc.events.filter(g=>g.type==='GOAL').map(g=><option key={g.id} value={g.id}>Phút {g.minute} · {players.find(p=>p.id===g.playerId)?.fullName}</option>)}</select></label>}
 {e.type==='SUBSTITUTION'&&<label>Cầu thủ vào sân<select aria-label="Cầu thủ vào sân" disabled={!edit} value={e.relatedPlayerId??''} onChange={v=>patch(e.id,{relatedPlayerId:v.target.value})}><option value="">Chọn cầu thủ</option>{players.map(p=><option key={p.id} value={p.id}>{p.fullName}</option>)}</select></label>}</section>
 {edit&&<Button label="Xóa sự kiện" variant="ghost" onClick={()=>setDoc({...doc,events:doc.events.filter(x=>x.id!==e.id&&x.goalEventId!==e.id)})}/>}</fieldset>)}
 {edit&&<Button label="Thêm sự kiện" onClick={()=>setDoc({...doc,events:[...doc.events,{id:crypto.randomUUID(),type:'GOAL',minute:0,playerId:players[0]?.id??''}]})}/>}</section>
 <section className="panel"><section className="actions">{data.canEdit&&<Button label="Lưu nháp" isDisabled={busy} onClick={()=>void action('draft')}/>} {data.canSubmit&&<Button label="Gửi biên bản" isDisabled={busy} onClick={()=>void action('submit')}/>} {data.canConfirm&&<Button label="Xác nhận" isDisabled={busy} onClick={()=>void action('confirm')}/>}</section>
 {data.canReturn&&<><label>Lý do trả lại<textarea value={reason} disabled={busy} onChange={e=>setReason(e.target.value)}/></label><Button label="Trả lại" isDisabled={busy||!reason.trim()} onClick={()=>void action('return')}/></>}</section></>}
 {!!data.statistics?.length&&<section className="panel"><h2>Thống kê đã xác nhận</h2>{data.statistics.map(s=><p key={s.playerId}>{s.fullName}: {s.goals} bàn · {s.ownGoals} phản lưới · {s.assists} kiến tạo · {s.yellowCards} vàng / {s.redCards} đỏ</p>)}</section>}
 <section className="panel"><h2>Lịch sử thao tác</h2>{data.history.map((a,i)=><p key={i}>{a.kind} · {a.actorName} · {new Date(a.at).toLocaleString('vi-VN',{timeZone:'Asia/Ho_Chi_Minh'})}{a.reason&&` · ${a.reason}`}{a.snapshot.previousResult&&` · Kết quả cũ ${a.snapshot.previousResult.homeScore}–${a.snapshot.previousResult.awayScore}`}</p>)}<Button label="Tải lại biên bản" isDisabled={busy} onClick={()=>void load()}/></section></>;
}
