-- Запускать в учебной базе после установки схемы, функций и триггеров.
-- Проверки TRUNCATE требуют блокировок. ROLLBACK не возвращает номера последовательностей.
BEGIN;
SET LOCAL lock_timeout = '3s';

CREATE FUNCTION pg_temp.verify(ok boolean, scenario text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
 IF ok IS NOT TRUE THEN RAISE EXCEPTION 'Проверка не пройдена: %', scenario; END IF;
 RAISE NOTICE 'OK: %', scenario;
END $$;

-- Не принимаем за успех случайную ошибку SQL или отказ другого обработчика.
CREATE FUNCTION pg_temp.reject(cmd text, expected text, handler text, scenario text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE ctx text;
BEGIN
 BEGIN
  EXECUTE cmd;
 EXCEPTION WHEN raise_exception THEN
  GET STACKED DIAGNOSTICS ctx = PG_EXCEPTION_CONTEXT;
  IF SQLERRM <> expected OR strpos(ctx, handler || '()') = 0 THEN RAISE; END IF;
  RAISE NOTICE 'OK: % — %', scenario, SQLERRM;
  RETURN;
 END;
 RAISE EXCEPTION 'Ожидался отказ: %', scenario;
END $$;

-- material_added не имеет собственного запрета. Имитируем отказ записи
-- в складской таблице и проверяем откат INSERT в родительской таблице.
DO $$
DECLARE ctx text; failed_rule text;
BEGIN
 BEGIN
  ALTER TABLE material_stocks ADD CONSTRAINT test_no_new_stock CHECK (false) NOT VALID;
  INSERT INTO materials(name,unit,unit_price) VALUES ('Контроль отказа склада','кг',1);
  RAISE EXCEPTION 'Ожидалась ошибка инициализации склада';
 EXCEPTION WHEN check_violation THEN
  GET STACKED DIAGNOSTICS ctx = PG_EXCEPTION_CONTEXT, failed_rule = CONSTRAINT_NAME;
  IF failed_rule <> 'test_no_new_stock' OR strpos(ctx,'init_stock()')=0 THEN RAISE; END IF;
 END;
 PERFORM pg_temp.verify(NOT EXISTS(SELECT FROM materials WHERE name='Контроль отказа склада'),
  'material_added: при отказе склада материал не создан');
END $$;

DO $$
DECLARE
 steel integer; paint integer; pid integer; wid integer; oid bigint; receipt bigint;
 stock_err text := 'Прямая правка material_stocks запрещена';
 move_err text := 'Прямая правка material_movements запрещена';
 log_err text := 'Прямая правка order_status_history запрещена';
BEGIN
 INSERT INTO materials(name,unit,unit_price) VALUES ('Сталь для проверки','кг',95) RETURNING id INTO steel;
 INSERT INTO materials(name,unit,unit_price) VALUES ('Грунт для проверки','кг',320) RETURNING id INTO paint;
 PERFORM pg_temp.verify((SELECT count(*)=2 FROM material_stocks WHERE material_id IN (steel,paint) AND balance=0),
  'material_added, stock_guard: созданы нулевые остатки');

 INSERT INTO material_movements(material_id,kind,quantity,unit_price)
 VALUES(steel,'RECEIPT',10,95) RETURNING id INTO receipt;
 PERFORM pg_temp.verify((SELECT balance=10 FROM material_stocks WHERE material_id=steel),
  'movement_added, stock_guard, movement_guard: поступление 10 кг');
 PERFORM pg_temp.reject(format('INSERT INTO material_stocks(material_id) VALUES(%s)',steel),stock_err,'guard_ledger','stock_guard: вставка');
 PERFORM pg_temp.reject(format('UPDATE material_stocks SET balance=100 WHERE material_id=%s',steel),stock_err,'guard_ledger','stock_guard: изменение');
 PERFORM pg_temp.reject(format('DELETE FROM material_stocks WHERE material_id=%s',steel),stock_err,'guard_ledger','stock_guard: удаление');
 PERFORM pg_temp.reject(format('UPDATE material_movements SET quantity=20 WHERE id=%s',receipt),move_err,'guard_ledger','movement_guard: изменение');
 PERFORM pg_temp.reject(format('DELETE FROM material_movements WHERE id=%s',receipt),move_err,'guard_ledger','movement_guard: удаление');

 INSERT INTO products(name) VALUES ('Контрольный корпус') RETURNING id INTO pid;
 INSERT INTO workshops(name) VALUES ('Контрольный цех') RETURNING id INTO wid;
 PERFORM pg_temp.reject(format(
  'INSERT INTO production_orders(product_id,workshop_id,quantity,due_date,status) VALUES(%s,%s,2,current_date+7,''DONE'')',pid,wid),
  'Начальный статус только NEW','check_order','order_check: недопустимый начальный статус');
 INSERT INTO production_orders(product_id,workshop_id,quantity,due_date)
 VALUES(pid,wid,2,current_date+7) RETURNING id INTO oid;
 PERFORM pg_temp.verify(EXISTS(SELECT FROM order_status_history WHERE order_id=oid AND old_status IS NULL AND new_status='NEW'),
  'order_check, order_audit, audit_guard: новый заказ зарегистрирован');
 PERFORM pg_temp.reject(format('UPDATE production_orders SET status=''DONE'' WHERE id=%s',oid),
  'Недопустимый переход NEW -> DONE','check_order','order_check: пропуск производства');
 PERFORM pg_temp.reject(format('SELECT start_production(%s)',oid),
  'Нет норм расхода для изделия '||pid,'record_order','order_audit: нет норм расхода');
 PERFORM pg_temp.reject(format('INSERT INTO order_status_history(order_id,old_status,new_status) VALUES(%s,''NEW'',''IN_PROGRESS'')',oid),
  log_err,'guard_ledger','audit_guard: подмена события');
 PERFORM pg_temp.reject(format('UPDATE order_status_history SET changed_at=now() WHERE order_id=%s',oid),log_err,'guard_ledger','audit_guard: изменение');
 PERFORM pg_temp.reject(format('DELETE FROM order_status_history WHERE order_id=%s',oid),log_err,'guard_ledger','audit_guard: удаление');
 PERFORM pg_temp.reject(format('INSERT INTO material_movements(material_id,kind,order_id,quantity,unit_price) VALUES(%s,''ISSUE'',%s,1,95)',steel,oid),
  move_err,'guard_ledger','issue_guard: ручное списание');

 INSERT INTO product_materials(product_id,material_id,quantity_per_unit)
 VALUES(pid,steel,2.5),(pid,paint,0.125);
 PERFORM pg_temp.verify(calculate_order_cost(oid)=555,'Плановая стоимость двух изделий');
 PERFORM pg_temp.reject(format('SELECT start_production(%s)',oid),
  'Недостаточно материала '||paint,'apply_movement','movement_added: нехватка второго материала');
 PERFORM pg_temp.verify((SELECT balance=10 FROM material_stocks WHERE material_id=steel)
  AND NOT EXISTS(SELECT FROM material_movements WHERE order_id=oid)
  AND (SELECT count(*)=1 FROM order_status_history WHERE order_id=oid)
  AND (SELECT status='NEW' AND started_at IS NULL FROM production_orders WHERE id=oid),
  'Дефицит: первое списание, статус и журнал откатились вместе');

 INSERT INTO material_movements(material_id,kind,quantity,unit_price) VALUES(paint,'RECEIPT',0.25,320);
 PERFORM start_production(oid);
 PERFORM pg_temp.verify((SELECT count(*)=2 FROM material_movements WHERE order_id=oid AND kind='ISSUE')
  AND (SELECT balance=5 FROM material_stocks WHERE material_id=steel)
  AND (SELECT balance=0 FROM material_stocks WHERE material_id=paint),
  'issue_guard, movement_added: штатное списание 5 кг стали и 0,25 кг грунта');
 PERFORM pg_temp.reject(format('UPDATE production_orders SET quantity=3 WHERE id=%s',oid),
  'Заказ уже запущен','check_order','order_check: изменение объёма после запуска');
 UPDATE materials SET unit_price=1 WHERE id=steel;
 PERFORM pg_temp.verify(calculate_order_cost(oid)=555,'Сумма списания сохранена после смены цены');
 UPDATE production_orders SET status='DONE' WHERE id=oid;
 PERFORM pg_temp.verify((SELECT array_agg(new_status ORDER BY id)=ARRAY['NEW','IN_PROGRESS','DONE']
  AND array_agg(old_status ORDER BY id)=ARRAY[NULL,'NEW','IN_PROGRESS']
  FROM order_status_history WHERE order_id=oid)
  AND (SELECT completed_at>=started_at FROM production_orders WHERE id=oid),
  'order_check, order_audit: три события по порядку и корректные даты');
 PERFORM pg_temp.verify((SELECT orders=1 AND finished=1 AND material_cost=555
  FROM get_workshop_report(current_date,current_date) WHERE workshop='Контрольный цех'),'Отчёт по цеху');

 -- Эти триггеры всегда запрещают TRUNCATE. Разрешены штатные записи выше.
 PERFORM pg_temp.reject('TRUNCATE material_stocks',stock_err,'guard_ledger','stock_clear');
 PERFORM pg_temp.reject('TRUNCATE material_movements',move_err,'guard_ledger','movement_clear');
 PERFORM pg_temp.reject('TRUNCATE order_status_history',log_err,'guard_ledger','audit_clear');
 PERFORM pg_temp.verify((SELECT balance=5 FROM material_stocks WHERE material_id=steel)
  AND (SELECT count(*)=2 FROM material_movements WHERE order_id=oid)
  AND (SELECT count(*)=3 FROM order_status_history WHERE order_id=oid),
  'stock_clear, movement_clear, audit_clear: штатные записи сохранены');
END $$;
ROLLBACK;
