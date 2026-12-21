-- Desempenho: salvar uma regra estourava o statement_timeout no servidor modesto. O recálculo
-- completo (refresh_rule_matches) chama rule_category por transação, e esta normalizava o padrão
-- de cada regra (norm_text: unaccent + regexp_replace) para cada par transação × regra
-- (~270 mil vezes com 3 mil transações e 90 regras).
-- Agora o padrão normalizado fica guardado na regra (pattern_norm), calculado ao salvar por um
-- gatilho BEFORE. Resultado idêntico: a mesma comparação, com o valor já pronto.

ALTER TABLE fin.category_rules ADD COLUMN pattern_norm text;

CREATE FUNCTION fin.trg_rule_pattern_norm() RETURNS trigger
LANGUAGE plpgsql SET search_path = fin, pg_temp AS $$
BEGIN
  NEW.pattern_norm := CASE WHEN NEW.match_type = 'contains' THEN fin.norm_text(NEW.pattern) END;
  RETURN NEW;
END $$;

CREATE TRIGGER rule_pattern_norm
BEFORE INSERT OR UPDATE OF match_type, pattern ON fin.category_rules
FOR EACH ROW EXECUTE FUNCTION fin.trg_rule_pattern_norm();

-- Preenche as regras existentes (o gatilho de statement recalcula o cache; resultado igual).
UPDATE fin.category_rules SET pattern = pattern;

CREATE OR REPLACE FUNCTION fin.rule_category(p_account_id bigint, p_operation_type text, dn text) RETURNS bigint
LANGUAGE sql STABLE SET search_path = fin, pg_temp AS $$
  SELECT cr.category_id
  FROM fin.category_rules cr
  WHERE cr.enabled
    AND (cr.account_id IS NULL OR cr.account_id = p_account_id)
    AND CASE cr.match_type
          WHEN 'operation_type' THEN p_operation_type = cr.pattern
          WHEN 'contains' THEN position(cr.pattern_norm IN dn) > 0
          WHEN 'regex' THEN dn ~* cr.pattern
        END
  ORDER BY cr.priority, cr.id
  LIMIT 1
$$;

-- Regra nova (o caso comum, POST /api/regras): só as transações que ela pega podem mudar de
-- categoria, então só essas são reavaliadas (contra todas as regras, na ordem de sempre). Mudar ou
-- apagar regra continua recalculando tudo.
CREATE FUNCTION fin.trg_rules_inserted() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = fin, pg_temp AS $$
BEGIN
  WITH hit AS MATERIALIZED (
    SELECT t.id, t.account_id, t.operation_type, t.dn
    FROM (SELECT id, account_id, operation_type, fin.norm_text(description) AS dn
          FROM fin.transactions) t
    WHERE EXISTS (
      SELECT 1 FROM new_rules cr
      WHERE cr.enabled
        AND (cr.account_id IS NULL OR cr.account_id = t.account_id)
        AND CASE cr.match_type
              WHEN 'operation_type' THEN t.operation_type = cr.pattern
              WHEN 'contains' THEN position(cr.pattern_norm IN t.dn) > 0
              WHEN 'regex' THEN t.dn ~* cr.pattern
            END)
  )
  INSERT INTO fin.transaction_rule_matches (transaction_id, category_id)
  SELECT h.id, r.category_id
  FROM hit h
  CROSS JOIN LATERAL (SELECT fin.rule_category(h.account_id, h.operation_type, h.dn) AS category_id) r
  WHERE r.category_id IS NOT NULL
  ON CONFLICT (transaction_id) DO UPDATE SET category_id = EXCLUDED.category_id;
  RETURN NULL;
END $$;

DROP TRIGGER rules_changed ON fin.category_rules;

CREATE TRIGGER rules_inserted
AFTER INSERT ON fin.category_rules
REFERENCING NEW TABLE AS new_rules
FOR EACH STATEMENT EXECUTE FUNCTION fin.trg_rules_inserted();

CREATE TRIGGER rules_changed
AFTER UPDATE OR DELETE OR TRUNCATE ON fin.category_rules
FOR EACH STATEMENT EXECUTE FUNCTION fin.trg_rules_changed();
