CREATE FUNCTION guard_ledger() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='TRUNCATE' OR pg_trigger_depth()=1 THEN
  RAISE EXCEPTION 'Прямая правка % запрещена',TG_TABLE_NAME;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER stock_guard BEFORE INSERT OR UPDATE OR DELETE ON material_stocks
 FOR EACH ROW EXECUTE FUNCTION guard_ledger();
CREATE TRIGGER audit_guard BEFORE INSERT OR UPDATE OR DELETE ON order_status_history
 FOR EACH ROW EXECUTE FUNCTION guard_ledger();
CREATE TRIGGER movement_guard BEFORE UPDATE OR DELETE ON material_movements
 FOR EACH ROW EXECUTE FUNCTION guard_ledger();
CREATE TRIGGER issue_guard BEFORE INSERT ON material_movements
 FOR EACH ROW WHEN (NEW.kind='ISSUE') EXECUTE FUNCTION guard_ledger();
CREATE TRIGGER stock_clear BEFORE TRUNCATE ON material_stocks EXECUTE FUNCTION guard_ledger();
CREATE TRIGGER audit_clear BEFORE TRUNCATE ON order_status_history EXECUTE FUNCTION guard_ledger();
CREATE TRIGGER movement_clear BEFORE TRUNCATE ON material_movements EXECUTE FUNCTION guard_ledger();

CREATE FUNCTION init_stock() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 INSERT INTO material_stocks(material_id) VALUES(NEW.id);
 RETURN NEW;
END $$;
CREATE TRIGGER material_added AFTER INSERT ON materials FOR EACH ROW EXECUTE FUNCTION init_stock();

CREATE FUNCTION apply_movement() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 UPDATE material_stocks SET balance=balance+
  CASE NEW.kind WHEN 'RECEIPT' THEN NEW.quantity ELSE -NEW.quantity END
 WHERE material_id=NEW.material_id AND (NEW.kind='RECEIPT' OR balance>=NEW.quantity);
 IF NOT FOUND THEN RAISE EXCEPTION 'Недостаточно материала %',NEW.material_id; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER movement_added AFTER INSERT ON material_movements FOR EACH ROW EXECUTE FUNCTION apply_movement();

CREATE FUNCTION check_order() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.status<>'NEW' THEN RAISE EXCEPTION 'Начальный статус только NEW'; END IF;
  RETURN NEW;
 END IF;
 IF (NEW.id,NEW.created_at,NEW.started_at,NEW.completed_at) IS DISTINCT FROM
    (OLD.id,OLD.created_at,OLD.started_at,OLD.completed_at) THEN
  RAISE EXCEPTION 'Служебные поля заказа защищены';
 END IF;
 IF OLD.status<>'NEW' AND (NEW.product_id,NEW.quantity,NEW.workshop_id)
  IS DISTINCT FROM (OLD.product_id,OLD.quantity,OLD.workshop_id) THEN
  RAISE EXCEPTION 'Заказ уже запущен';
 END IF;
 IF NEW.status=OLD.status THEN RETURN NEW; END IF;
 IF OLD.status='NEW' AND NEW.status='IN_PROGRESS' THEN NEW.started_at=clock_timestamp();
 ELSIF OLD.status='IN_PROGRESS' AND NEW.status='DONE' THEN NEW.completed_at=clock_timestamp();
 ELSE RAISE EXCEPTION 'Недопустимый переход % -> %',OLD.status,NEW.status;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER order_check BEFORE INSERT OR UPDATE ON production_orders FOR EACH ROW EXECUTE FUNCTION check_order();

CREATE FUNCTION record_order() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='UPDATE' AND NEW.status=OLD.status THEN RETURN NEW; END IF;
 IF NEW.status='IN_PROGRESS' THEN
  INSERT INTO material_movements(material_id,order_id,kind,quantity,unit_price)
   SELECT m.id,NEW.id,'ISSUE',pm.quantity_per_unit*NEW.quantity,m.unit_price
   FROM product_materials pm JOIN materials m ON m.id=pm.material_id
   WHERE pm.product_id=NEW.product_id ORDER BY m.id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Нет норм расхода для изделия %',NEW.product_id; END IF;
 END IF;
 INSERT INTO order_status_history(order_id,old_status,new_status) VALUES(NEW.id,OLD.status,NEW.status);
 RETURN NEW;
END $$;
CREATE TRIGGER order_audit AFTER INSERT OR UPDATE ON production_orders FOR EACH ROW EXECUTE FUNCTION record_order();
