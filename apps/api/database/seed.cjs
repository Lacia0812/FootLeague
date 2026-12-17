const { Client } = require('pg');
const { createHash } = require('node:crypto');
const { resolve } = require('node:path');

// Reserved deterministic IDs for explicitly labelled synthetic fixtures only.
function id(name) {
  const hex=createHash('sha256').update('footleague-synthetic-v1:'+name).digest('hex');
  return `${hex.slice(0,8)}-${hex.slice(8,12)}-4${hex.slice(13,16)}-a${hex.slice(17,20)}-${hex.slice(20,32)}`;
}
async function seed(connectionString=process.env.DATABASE_URL) {
  const c=new Client({connectionString}); await c.connect();
  let inserted=0;
  const insert=async (table,data)=>{
    const keys=Object.keys(data);
    const result=await c.query(`INSERT INTO ${table} (${keys.join(',')}) VALUES(${keys.map((_,i)=>'$'+(i+1)).join(',')}) ON CONFLICT(id) DO NOTHING`,Object.values(data));
    inserted+=result.rowCount;
  };
  try {
    await c.query('BEGIN'); await c.query('SELECT pg_advisory_xact_lock(42003)');
    for(const role of ['ADMIN','ORGANIZER','TEAM_MANAGER','REFEREE','SPECTATOR']) {
      await insert('users',{id:id(role),email_normalized:`${role.toLowerCase()}@demo.footleague.invalid`,display_name:`DEMO ${role}`,status:'LOCKED',synthetic:true});
    }
    await insert('organizations',{id:id('org'),name:'DEMO — tổ chức tổng hợp',synthetic:true});
    const formats=[['league8','LEAGUE',8],['groups8','GROUP_KNOCKOUT',8],['cup12','KNOCKOUT',12],['league9','LEAGUE',9]];
    for(const [key,format,count] of formats) {
      const season=id(key), competition=id(key+'-competition');
      await insert('competitions',{id:competition,organization_id:id('org'),name:`DEMO ${key}`,slug:`synthetic-${key}`,description:'Synthetic demo data, not real participants'});
      await insert('seasons',{id:season,competition_id:competition,organization_id:id('org'),name:`DEMO ${key}`,slug:`synthetic-${key}-2027`,format,start_at:'2027-01-01T00:00:00Z',end_at:'2027-12-01T00:00:00Z',registration_deadline:'2026-12-25T00:00:00Z',synthetic:true});
      const rules={synthetic:true,format,maxTeams:32,maxPlayers:40,shirtMin:1,shirtMax:99,halfMinutes:45,halfTimeMinutes:15,substitutions:5,substitutionWindows:3,minRestHours:48,pitchBufferMinutes:30,regularReservationMinutes:135,knockoutReservationMinutes:195,points:{win:3,draw:1,loss:0},fairPlay:{yellow:1,twoYellow:3,red:4,yellowRed:5},yellowThreshold:3,groups:format==='GROUP_KNOCKOUT'?2:null,qualifiersPerGroup:format==='GROUP_KNOCKOUT'?2:null,ranking:['points','goalDifference','goalsFor','headToHeadPoints','headToHeadGoalDifference','headToHeadGoalsFor','fairPlay','documentedDraw']};
      await insert('rule_versions',{id:id(key+'-rules'),season_id:season,version_no:1,rules_json:rules,checksum:createHash('sha256').update(JSON.stringify(rules)).digest('hex')});
      await insert('stages',{id:id(key+'-stage'),season_id:season,rule_version_id:id(key+'-rules'),name:'DEMO initial stage',kind:format==='GROUP_KNOCKOUT'?'GROUP':format,position:1});
      for(let i=1;i<=count;i++) {
        const team=id(`${key}-team-${i}`), st=id(`${key}-st-${i}`);
        await insert('teams',{id:team,name:`DEMO ${key} Đội ${i}`,search_name:`demo ${key} doi ${i}`,synthetic:true});
        await insert('registrations',{id:id(`${key}-reg-${i}`),season_id:season,team_id:team,submitted_by:id('TEAM_MANAGER'),status:'APPROVED',decided_by:id('ORGANIZER'),reason:'Synthetic seed fixture, not a user approval flow'});
        await insert('season_teams',{id:st,season_id:season,team_id:team,registration_id:id(`${key}-reg-${i}`),snapshot:{name:`DEMO ${key} Đội ${i}`,synthetic:true}});
        for(let j=1;j<=11;j++) {
          const player=id(`${key}-player-${i}-${j}`);
          await insert('players',{id:player,display_name:`DEMO Cầu thủ ${i}-${j}`,search_name:`demo cau thu ${i}-${j}`,position:j===1?'GK':'FIELD',synthetic:true});
          await insert('season_players',{id:id(`${key}-sp-${i}-${j}`),season_id:season,season_team_id:st,player_id:player,shirt_no:j,position:j===1?'GK':'FIELD',snapshot:{displayName:`DEMO Cầu thủ ${i}-${j}`,synthetic:true}});
        }
        await insert('resources',{id:id(`${key}-resource-${i}`),kind:'TEAM',team_id:team});
      }
      await insert('role_bindings',{id:id(key+'-organizer-role'),user_id:id('ORGANIZER'),role:'ORGANIZER',scope_type:'SEASON',season_id:season});
    }
    await insert('role_bindings',{id:id('admin-role'),user_id:id('ADMIN'),role:'ADMIN',scope_type:'SYSTEM'});
    await insert('role_bindings',{id:id('spectator-role'),user_id:id('SPECTATOR'),role:'SPECTATOR',scope_type:'SYSTEM'});
    await insert('role_bindings',{id:id('manager-role'),user_id:id('TEAM_MANAGER'),role:'TEAM_MANAGER',scope_type:'TEAM',team_id:id('league8-team-1')});
    await insert('team_managers',{id:id('manager'),team_id:id('league8-team-1'),user_id:id('TEAM_MANAGER')});
    await insert('referee_profiles',{id:id('referee-profile'),user_id:id('REFEREE'),qualification:'Synthetic demo'});
    await insert('referee_teams',{id:id('referee-team'),organization_id:id('org'),name:'DEMO tổ trọng tài'});
    await insert('referee_team_members',{id:id('referee-member'),referee_team_id:id('referee-team'),referee_id:id('referee-profile'),starts_at:'2026-12-01Z'});
    await insert('venues',{id:id('venue'),organization_id:id('org'),name:'DEMO cụm sân'});
    await insert('pitches',{id:id('pitch'),venue_id:id('venue'),name:'DEMO sân 1'});
    await insert('resources',{id:id('pitch-resource'),kind:'PITCH',pitch_id:id('pitch')});
    await insert('resources',{id:id('referee-resource'),kind:'REFEREE',referee_id:id('referee-profile')});
    // One explicitly draft match for role scope only; not a generated schedule.
    await insert('matches',{id:id('draft-match'),season_id:id('league8'),stage_id:id('league8-stage'),round_no:1});
    await insert('role_bindings',{id:id('referee-role'),user_id:id('REFEREE'),role:'REFEREE',scope_type:'MATCH',match_id:id('draft-match')});
    await c.query('COMMIT'); return inserted;
  } catch(error) {await c.query('ROLLBACK');throw error;} finally {await c.end();}
}
module.exports={seed,id};
if(require.main===module) {
  process.loadEnvFile(resolve(__dirname,'../../../.env'));
  seed().then(n=>console.log(`Synthetic seed: ${n} inserted; existing rows preserved; accounts locked, no passwords`)).catch(e=>{
    console.error(`Seed failed: ${e.code||'CHECK_SEED'}; transaction rolled back`);process.exitCode=1;
  });
}
