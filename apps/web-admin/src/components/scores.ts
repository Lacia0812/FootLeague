import type {Score,Game,CupMatch} from './types';

export const matchGoals=(s:Score)=>({home:s.home+(s.extraHome??0),away:s.away+(s.extraAway??0)});
export function scoreLabel(s:Score|null){
  if(!s)return 'Chưa có tỷ số';
  const g=matchGoals(s);
  return `${g.home}–${g.away}${s.extraHome!=null?' sau hiệp phụ':''}`;
}
export function scoreDetails(s:Score|null){
  if(!s)return '';
  return [s.extraHome!=null?`90 phút: ${s.home}–${s.away} · Hiệp phụ: ${s.extraHome}–${s.extraAway}`:'',
    s.penaltyHome!=null?`Luân lưu: ${s.penaltyHome}–${s.penaltyAway}`:''].filter(Boolean).join(' · ');
}
export function aggregateLabel(g:Game){
  const a=g.aggregate;if(!a)return '';
  const home=a.homeId===g.homeId?g.homeName:g.awayName;
  const away=a.awayId===g.awayId?g.awayName:g.homeName;
  return `Tổng hai lượt: ${home} ${a.home}–${a.away} ${away} (${a.played}/${a.legs} lượt)`;
}
export function nodeAggregate(home:string,matches:CupMatch[]){
  if(matches.length<2)return '';
  let h=0,a=0;
  for(const m of matches){if(!m.score)continue;const g=matchGoals(m.score);h+=m.home===home?g.home:g.away;a+=m.home===home?g.away:g.home;}
  return `Tổng hai lượt: ${h}–${a} (${matches.filter(m=>m.score).length}/${matches.length} lượt)`;
}
