import { Injectable } from '@nestjs/common';
import { AuthStore } from '../auth/store';
import { Permissions } from '../auth/permissions';
import { Identity } from '../auth/sessions';
import { AuthError, object, string, uuid } from '../auth/input';
import { instant, invalid, notFound, conflict, Row } from '../booking/booking.support';
import { predictionSettings } from '../config';
import { Coefficients, FEATURE_SPEC, FEATURE_SPEC_HASH, basisPoints, exactProbabilities, featuresAt, softmax } from './features';
import { liveCounts, loadHistory } from './history';

export const DISCLAIMER = 'Chỉ mang tính tham khảo';
export const INSUFFICIENT_TEXT = 'Chưa đủ dữ liệu để dự đoán';
const SOURCES = ['REAL_OFFICIAL', 'SIMULATED'];
const STARTED = ['LIVE', 'FINISHED', 'SUBMITTED', 'CONFIRMED', 'ABANDONED'];
const finite = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v) && Math.abs(v) <= 1000;
const nonNegInt = (v: unknown): v is number => typeof v === 'number' && Number.isSafeInteger(v) && v >= 0;
const verifiedProvenance = (audit: Row): boolean => audit?.provenance?.verified === true && audit.provenance.containsTestData === false && typeof audit.provenance.reviewReference === 'string' && audit.provenance.reviewReference.trim().length > 0;

/**
 * EX-08: advisory prediction. Read-only on every official table: the public endpoint only SELECTs, the admin endpoints write ONLY prediction_models
 * (+ audit_logs). Server-side sufficiency is derived from the audit and live data - a client can never declare a model sufficient.
 */
@Injectable()
export class PredictionService {
  constructor(private readonly store: AuthStore, private readonly permissions: Permissions) {}

  private sufficientFor(counts: { total: number; HOME: number; DRAW: number; AWAY: number }, s = predictionSettings()) {
    return counts.total >= s.minMatches && counts.HOME >= s.minPerClass && counts.DRAW >= s.minPerClass && counts.AWAY >= s.minPerClass;
  }

  // ---------- public ----------
  async forMatch(matchId: string) {
    uuid(matchId);
    const m = (await this.store.pool.query(`SELECT m.id,m.status,m.actual_started_at,s.format,ht.team_id AS home,atm.team_id AS away,COALESCE(m.actual_started_at,sa.starts_at) AS kickoff_at,
        floor(extract(epoch FROM COALESCE(m.actual_started_at,sa.starts_at))*1000)::bigint AS kickoff_ms
      FROM matches m JOIN seasons s ON s.id=m.season_id AND s.is_public
      JOIN match_slots hs ON hs.match_id=m.id AND hs.side='HOME' JOIN match_slots aws ON aws.match_id=m.id AND aws.side='AWAY'
      LEFT JOIN season_teams ht ON ht.id=hs.resolved_team_id LEFT JOIN season_teams atm ON atm.id=aws.resolved_team_id
      LEFT JOIN schedule_assignments sa ON sa.match_id=m.id AND sa.schedule_version_id=s.published_schedule_id WHERE m.id=$1`, [matchId])).rows[0];
    if (!m) throw notFound();
    const no = (reason: string, extra: Row = {}) => ({ available: false, reason, matchId, message: INSUFFICIENT_TEXT, disclaimer: DISCLAIMER, ...extra });
    if (STARTED.includes(m.status) || m.actual_started_at) return no('MATCH_STARTED', { message: 'Dự đoán chỉ hiển thị trước giờ khai cuộc' });
    if (m.status !== 'SCHEDULED') return no('NOT_UPCOMING');
    if (!m.home || !m.away) return no('TEAMS_UNRESOLVED');
    if (!m.kickoff_ms) return no('NO_KICKOFF');
    const kickoffMs = Number(m.kickoff_ms);
    if (kickoffMs <= Date.now()) return no('MATCH_STARTED', { message: 'Dự đoán chỉ hiển thị trước giờ khai cuộc' });
    const settings = predictionSettings();
    if (!settings.enabled) return no('FEATURE_DISABLED');
    const counts = await liveCounts(this.store.pool);
    const required = { minMatches: settings.minMatches, minPerClass: settings.minPerClass };
    if (!this.sufficientFor(counts, settings)) return no('INSUFFICIENT_DATA', { counts, required });
    const model = (await this.store.pool.query('SELECT version,trained_at,feature_spec_hash,coefficients,dataset_audit FROM prediction_models WHERE is_active AND sufficient')).rows[0];
    if (!model) return no('NO_ACTIVE_MODEL', { counts, required });
    if (!verifiedProvenance(model.dataset_audit)) return no('UNVERIFIED_PROVENANCE');
    const c = this.coefficients(model.coefficients);
    if (!c || model.feature_spec_hash !== FEATURE_SPEC_HASH) return no('MODEL_INVALID');
    // League format does not establish physical home-venue advantage.
    const x = featuresAt(await loadHistory(this.store.pool, kickoffMs), m.home, m.away, kickoffMs, false);
    const bp = basisPoints(softmax(c, x));
    return { available: true, matchId, modelVersion: model.version, trainedAt: new Date(model.trained_at).toISOString(), algorithm: 'LOGISTIC_REGRESSION', kickoffAt: new Date(m.kickoff_at).toISOString(),
      probabilities: exactProbabilities(bp), basisPoints: { home: bp[0], draw: bp[1], away: bp[2] }, disclaimer: DISCLAIMER };
  }

  private coefficients(raw: unknown): Coefficients | null {
    const c = raw as Coefficients;
    const ok = c && Array.isArray(c.classOrder) && c.classOrder.join() === 'HOME,DRAW,AWAY' && Array.isArray(c.features) && c.features.join() === FEATURE_SPEC.features.join()
      && Array.isArray(c.weights) && c.weights.length === 3 && c.weights.every(r => Array.isArray(r) && r.length === FEATURE_SPEC.features.length && r.every(finite))
      && Array.isArray(c.intercept) && c.intercept.length === 3 && c.intercept.every(finite);
    return ok ? c : null;
  }

  // ---------- admin ----------
  async list(identity: Identity) {
    return this.store.transaction(async c => {
      await this.permissions.admin(c, identity);
      const rows = (await c.query('SELECT id,version,algorithm,trained_at,feature_spec_hash,dataset_audit,sufficient,is_active,created_at,activated_at FROM prediction_models ORDER BY created_at DESC,id')).rows;
      const settings = predictionSettings();
      return { enabled: settings.enabled, required: { minMatches: settings.minMatches, minPerClass: settings.minPerClass }, liveCounts: await liveCounts(c), featureSpecHash: FEATURE_SPEC_HASH,
        models: rows.map(r => ({ id: r.id, version: r.version, algorithm: r.algorithm, trainedAt: new Date(r.trained_at).toISOString(), featureSpecHash: r.feature_spec_hash, datasetAudit: r.dataset_audit, sufficient: r.sufficient, isActive: r.is_active, createdAt: r.created_at, activatedAt: r.activated_at })) };
    });
  }

  async register(identity: Identity, input: unknown, requestId: string) {
    const b = object(input, ['version', 'algorithm', 'trainedAt', 'featureSpecHash', 'datasetAudit', 'coefficients', 'reason']);
    const version = string(b.version, 'version', 3, 60); if (!/^[A-Za-z0-9._-]+$/.test(version)) throw invalid('version', 'Letters, digits, . _ - only');
    if (b.algorithm !== 'LOGISTIC_REGRESSION') throw invalid('algorithm', 'Only LOGISTIC_REGRESSION is served');
    const trainedAt = instant(b.trainedAt, 'trainedAt'); if (trainedAt > Date.now() + 5 * 60_000) throw invalid('trainedAt', 'Must not be in the future');
    if (b.featureSpecHash !== FEATURE_SPEC_HASH) throw invalid('featureSpecHash', 'Does not match the server feature specification');
    const coefficients = this.coefficients(b.coefficients); if (!coefficients) throw invalid('coefficients', 'Expected classOrder HOME/DRAW/AWAY, the spec feature names, 3x6 weights and 3 intercepts');
    const reason = string(b.reason ?? 'Đăng ký mô hình dự đoán', 'reason', 5, 500).trim();
    const a = b.datasetAudit as Row | undefined;
    if (!a || typeof a !== 'object' || Array.isArray(a) || JSON.stringify(a).length > 20_000) throw invalid('datasetAudit', 'Audit object required (max 20 KB)');
    const counts = a.counts as Row | undefined;
    if (!SOURCES.includes(a.source) || !nonNegInt(a.total) || !counts || !['HOME', 'DRAW', 'AWAY'].every(k => nonNegInt(counts[k])) || counts.HOME + counts.DRAW + counts.AWAY !== a.total) throw invalid('datasetAudit', 'source, total and HOME/DRAW/AWAY counts (summing to total) required');
    // Never trust a client-declared flag: simulated data can never be sufficient, real data must meet the SRS thresholds.
    const sufficient = a.source === 'REAL_OFFICIAL' && verifiedProvenance(a) && this.sufficientFor({ total: a.total, HOME: counts.HOME, DRAW: counts.DRAW, AWAY: counts.AWAY });
    return this.store.transaction(async c => {
      await this.permissions.admin(c, identity);
      let row: Row;
      try {
        row = (await c.query('INSERT INTO prediction_models(version,algorithm,trained_at,feature_spec_hash,dataset_audit,sufficient,coefficients,registered_by) VALUES($1,$2,$3,$4,$5,$6,$7,$8) RETURNING id',
          [version, b.algorithm, new Date(trainedAt).toISOString(), FEATURE_SPEC_HASH, JSON.stringify(a), sufficient, JSON.stringify(coefficients), identity.userId])).rows[0];
      } catch (e) { if ((e as { code?: string }).code === '23505') throw conflict('VERSION_EXISTS', 'Model version already registered'); throw e; }
      await this.permissions.audit(c, identity.userId, 'PREDICTION_MODEL_REGISTERED', 'prediction_model', row.id, null, { version, sufficient, source: a.source, total: a.total }, reason, requestId);
      return { id: row.id, version, sufficient, isActive: false };
    });
  }

  async setActive(identity: Identity, id: string, active: boolean, input: unknown, requestId: string) {
    uuid(id); const reason = string(object(input, ['reason']).reason, 'reason', 5, 500).trim();
    return this.store.transaction(async c => {
      await c.query('SELECT pg_advisory_xact_lock(42019)'); await this.permissions.admin(c, identity);
      const m = (await c.query('SELECT id,version,sufficient,is_active,feature_spec_hash,dataset_audit FROM prediction_models WHERE id=$1 FOR UPDATE', [id])).rows[0];
      if (!m) throw new AuthError('NOT_FOUND', 'Resource not found', 404);
      if (m.is_active === active) return { id, version: m.version, isActive: active };
      if (active) {
        if (!verifiedProvenance(m.dataset_audit)) throw conflict('MODEL_INSUFFICIENT_DATA', 'Dataset provenance must be reviewed before activation');
        if (!m.sufficient) throw conflict('MODEL_INSUFFICIENT_DATA', 'A model trained on insufficient or simulated data cannot be activated for real matches');
        if (m.feature_spec_hash !== FEATURE_SPEC_HASH) throw conflict('FEATURE_SPEC_MISMATCH', 'Model was trained with a different feature specification');
        const counts = await liveCounts(c);
        if (!this.sufficientFor(counts)) throw conflict('INSUFFICIENT_DATA', 'The system does not hold enough official historical matches yet', { counts, required: { minMatches: predictionSettings().minMatches, minPerClass: predictionSettings().minPerClass } });
        await c.query('UPDATE prediction_models SET is_active=false WHERE is_active');
        await c.query('UPDATE prediction_models SET is_active=true,activated_at=now(),activated_by=$2 WHERE id=$1', [id, identity.userId]);
      } else await c.query('UPDATE prediction_models SET is_active=false WHERE id=$1', [id]);
      await this.permissions.audit(c, identity.userId, active ? 'PREDICTION_MODEL_ACTIVATED' : 'PREDICTION_MODEL_DEACTIVATED', 'prediction_model', id, { isActive: m.is_active }, { isActive: active }, reason, requestId);
      return { id, version: m.version, isActive: active };
    });
  }
}
