-- P19 / EX-08: advisory win-draw-loss prediction. The registry stores ONLY the served Logistic Regression coefficients; Random Forest is an offline comparison model.
-- Nothing here references or writes results, standings, qualification or schedules: predictions are computed on request and never stored against a match.
CREATE TABLE prediction_models (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 version text NOT NULL UNIQUE CHECK(version ~ '^[A-Za-z0-9._-]{3,60}$'),
 algorithm text NOT NULL CHECK(algorithm IN ('LOGISTIC_REGRESSION')),
 trained_at timestamptz NOT NULL,
 feature_spec_hash text NOT NULL CHECK(feature_spec_hash ~ '^[a-f0-9]{64}$'),
 dataset_audit jsonb NOT NULL,
 sufficient boolean NOT NULL,
 coefficients jsonb NOT NULL,
 is_active boolean NOT NULL DEFAULT false,
 registered_by uuid NOT NULL REFERENCES users,
 created_at timestamptz NOT NULL DEFAULT now(),
 activated_at timestamptz, activated_by uuid REFERENCES users,
 CHECK(NOT is_active OR sufficient)
);
-- At most one active model at a time.
CREATE UNIQUE INDEX prediction_one_active ON prediction_models((true)) WHERE is_active;
-- A registered model is evidence: only the activation columns may change, and rows are never deleted.
CREATE FUNCTION protect_prediction_model() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'IMMUTABLE_RECORD' USING ERRCODE='23514'; END IF;
 IF (NEW.id,NEW.version,NEW.algorithm,NEW.trained_at,NEW.feature_spec_hash,NEW.dataset_audit,NEW.sufficient,NEW.coefficients,NEW.registered_by,NEW.created_at)
    IS DISTINCT FROM (OLD.id,OLD.version,OLD.algorithm,OLD.trained_at,OLD.feature_spec_hash,OLD.dataset_audit,OLD.sufficient,OLD.coefficients,OLD.registered_by,OLD.created_at) THEN
  RAISE EXCEPTION 'IMMUTABLE_RECORD' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER prediction_model_guard BEFORE UPDATE OR DELETE ON prediction_models FOR EACH ROW EXECUTE FUNCTION protect_prediction_model();
