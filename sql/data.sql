-- Однократная загрузка после schema.sql, functions.sql и triggers.sql.
-- Один блок DO выполняется атомарно. Все даты учебные, время московское.
DO $load$
DECLARE
 base_day date := (now() AT TIME ZONE 'Europe/Moscow')::date;
 i int; p int; w int; o bigint; author bigint; ts timestamptz;
 doc text; r record; n int; total int := 0;
BEGIN
 PERFORM set_config('TimeZone','Europe/Moscow',true);
 LOCK TABLE production_orders, material_movements, materials, products, workshops, employees IN SHARE ROW EXCLUSIVE MODE;
 IF EXISTS (SELECT FROM production_orders) OR (SELECT count(*) FROM materials)<>3
 OR EXISTS(SELECT FROM employees) OR (SELECT count(*) FROM products)<>2
 OR (SELECT count(*) FROM material_movements) NOT IN (0,3) THEN
  RAISE EXCEPTION 'Загрузка предназначена для исходной схемы без заказов. Повторная загрузка отменена';
 END IF;
 INSERT INTO product_categories VALUES (5,'Детали приводов'),(6,'Защитные ограждения'),(7,'Трубопроводная арматура');
 INSERT INTO workshop_types VALUES (5,'Сварка'),(6,'Листовая обработка');
 INSERT INTO material_categories VALUES (5,'Покупные комплектующие'),(6,'Сварочные материалы'),(7,'Полимеры');
 INSERT INTO storage_conditions VALUES (5,'Закрытый стеллаж'),(6,'Отапливаемый склад');
 INSERT INTO attachment_types VALUES ('SPEC','Спецификация'),('ASSEMBLY','Инструкция по сборке');

 -- Учётные записи заблокированы для входа. Паролей в наборе нет.
 INSERT INTO employees(username,password_hash,role)
 SELECT login,'!',CASE WHEN k IN (1,18,33) THEN 'ADMIN' ELSE 'EMPLOYEE' END
 FROM unnest(ARRAY[
 'a_volkov','i_sokolova','m_orlov','v_kozlov','n_ivanova','d_lebedev','s_morozov','p_kuznetsov','e_petrova','k_smirnov',
 'o_ermakov','r_belova','l_vasileva','m_frolov','y_zhukov','a_zaitseva','b_egorov','i_pavlov','n_larina','f_popov',
 't_krylova','g_sidorov','u_shilova','d_titov','s_gusev','v_antonov','e_kiseleva','a_makarov','p_komarov','r_nikitin',
 'v_baranova','s_rybakov','m_kotova','k_fedorov','o_filippov','a_isaeva','l_zimin','y_gromov','i_zhdanov','b_vinogradov',
 'd_kalinin','m_gavrilova','t_denisov','n_bogdanov','s_ilyina','a_melnikov','o_lukin','v_osipov','g_tarasov','k_novikova'
 ]) WITH ORDINALITY AS t(login,k);

 INSERT INTO workshops(name,type_id)
 SELECT label||' №'||k,typ FROM (VALUES
 ('Цех механообработки',2),('Цех узловой сборки',3),('Цех сварных конструкций',5),
 ('Цех раскроя и гибки',6),('Цех защитных покрытий',4)
 ) s(label,typ) CROSS JOIN generate_series(1,6) k;

 -- По 4 типоразмера на семейство. Для каждой позиции указаны две нормы расхода.
 CREATE TEMP TABLE catalog_seed(
 title text,category int,typ int,raw text,raw_unit text,raw_cat int,price numeric,qty numeric,
 part text,part_unit text,part_cat int,part_price numeric,part_qty numeric
 ) ON COMMIT DROP;
 INSERT INTO catalog_seed VALUES
('Кожух привода 200 мм', 6, 6, 'Лист оцинкованный 0.7 мм', 'кг', 2, 125, 1.4, 'Заклёпка 4×10', 'шт.', 3, 3, 8),
('Кожух привода 300 мм', 6, 6, 'Лист оцинкованный 0.8 мм', 'кг', 2, 125, 2.03, 'Заклёпка 4×10', 'шт.', 3, 3, 8),
('Кожух привода 400 мм', 6, 6, 'Лист оцинкованный 1 мм', 'кг', 2, 125, 2.66, 'Заклёпка 4×10', 'шт.', 3, 3, 8),
('Кожух привода 500 мм', 6, 6, 'Лист оцинкованный 1.2 мм', 'кг', 2, 125, 3.29, 'Заклёпка 4×10', 'шт.', 3, 3, 8),
('Панель ограждения 600 мм', 6, 4, 'Лист холоднокатаный 1 мм', 'кг', 2, 110, 4.0, 'Эмаль серая', 'л', 4, 490, 0.18),
('Панель ограждения 800 мм', 6, 4, 'Лист холоднокатаный 1.2 мм', 'кг', 2, 110, 5.8, 'Эмаль серая', 'л', 4, 490, 0.225),
('Панель ограждения 1000 мм', 6, 4, 'Лист холоднокатаный 1.5 мм', 'кг', 2, 110, 7.6, 'Эмаль серая', 'л', 4, 490, 0.27),
('Панель ограждения 1200 мм', 6, 4, 'Лист холоднокатаный 2 мм', 'кг', 2, 110, 9.4, 'Эмаль серая', 'л', 4, 490, 0.315),
('Фланец DN 25', 7, 2, 'Круг Ст20 115 мм', 'кг', 2, 118, 2.0, 'Масло консервационное', 'л', 5, 310, 0.02),
('Фланец DN 40', 7, 2, 'Круг Ст20 150 мм', 'кг', 2, 118, 2.9, 'Масло консервационное', 'л', 5, 310, 0.025),
('Фланец DN 50', 7, 2, 'Круг Ст20 165 мм', 'кг', 2, 118, 3.8, 'Масло консервационное', 'л', 5, 310, 0.03),
('Фланец DN 80', 7, 2, 'Круг Ст20 200 мм', 'кг', 2, 118, 4.7, 'Масло консервационное', 'л', 5, 310, 0.035),
('Вал приводной 20 мм', 5, 2, 'Круг Ст45 24 мм', 'кг', 2, 132, 1.3, 'СОЖ концентрат', 'л', 5, 420, 0.04),
('Вал приводной 25 мм', 5, 2, 'Круг Ст45 30 мм', 'кг', 2, 132, 1.885, 'СОЖ концентрат', 'л', 5, 420, 0.05),
('Вал приводной 30 мм', 5, 2, 'Круг Ст45 36 мм', 'кг', 2, 132, 2.47, 'СОЖ концентрат', 'л', 5, 420, 0.06),
('Вал приводной 40 мм', 5, 2, 'Круг Ст45 45 мм', 'кг', 2, 132, 3.055, 'СОЖ концентрат', 'л', 5, 420, 0.07),
('Рама сварная 400 мм', 2, 5, 'Труба профильная 20×20 мм', 'кг', 2, 104, 5.0, 'Проволока Св-08Г2С', 'кг', 6, 215, 0.12),
('Рама сварная 600 мм', 2, 5, 'Труба профильная 25×25 мм', 'кг', 2, 104, 7.25, 'Проволока Св-08Г2С', 'кг', 6, 215, 0.15),
('Рама сварная 800 мм', 2, 5, 'Труба профильная 30×30 мм', 'кг', 2, 104, 9.5, 'Проволока Св-08Г2С', 'кг', 6, 215, 0.18),
('Рама сварная 1000 мм', 2, 5, 'Труба профильная 40×40 мм', 'кг', 2, 104, 11.75, 'Проволока Св-08Г2С', 'кг', 6, 215, 0.21),
('Опора сварная 100 мм', 2, 5, 'Уголок стальной 32×3 мм', 'кг', 2, 98, 2.0, 'Электроды МР-3', 'кг', 6, 255, 0.08),
('Опора сварная 150 мм', 2, 5, 'Уголок стальной 40×4 мм', 'кг', 2, 98, 2.9, 'Электроды МР-3', 'кг', 6, 255, 0.1),
('Опора сварная 200 мм', 2, 5, 'Уголок стальной 50×5 мм', 'кг', 2, 98, 3.8, 'Электроды МР-3', 'кг', 6, 255, 0.12),
('Опора сварная 250 мм', 2, 5, 'Уголок стальной 63×5 мм', 'кг', 2, 98, 4.7, 'Электроды МР-3', 'кг', 6, 255, 0.14),
('Крышка корпуса 150 мм', 2, 6, 'Лист алюминиевый 1.5 мм', 'кг', 2, 375, 0.45, 'Болт М8', 'шт.', 3, 6, 4),
('Крышка корпуса 200 мм', 2, 6, 'Лист алюминиевый 2 мм', 'кг', 2, 375, 0.652, 'Болт М8', 'шт.', 3, 6, 4),
('Крышка корпуса 250 мм', 2, 6, 'Лист алюминиевый 2.5 мм', 'кг', 2, 375, 0.855, 'Болт М8', 'шт.', 3, 6, 4),
('Крышка корпуса 300 мм', 2, 6, 'Лист алюминиевый 3 мм', 'кг', 2, 375, 1.058, 'Болт М8', 'шт.', 3, 6, 4),
('Втулка скольжения 16 мм', 5, 2, 'Пруток бронзовый 25 мм', 'кг', 2, 1250, 0.23, 'Смазка Литол-24', 'кг', 5, 385, 0.01),
('Втулка скольжения 20 мм', 5, 2, 'Пруток бронзовый 32 мм', 'кг', 2, 1250, 0.334, 'Смазка Литол-24', 'кг', 5, 385, 0.013),
('Втулка скольжения 25 мм', 5, 2, 'Пруток бронзовый 40 мм', 'кг', 2, 1250, 0.437, 'Смазка Литол-24', 'кг', 5, 385, 0.015),
('Втулка скольжения 32 мм', 5, 2, 'Пруток бронзовый 50 мм', 'кг', 2, 1250, 0.541, 'Смазка Литол-24', 'кг', 5, 385, 0.018),
('Ролик конвейерный 300 мм', 4, 3, 'Труба бесшовная 57×3 мм', 'кг', 2, 154, 1.3, 'Подшипник 6203', 'шт.', 5, 225, 2),
('Ролик конвейерный 400 мм', 4, 3, 'Труба бесшовная 60×3 мм', 'кг', 2, 154, 1.885, 'Подшипник 6203', 'шт.', 5, 225, 2),
('Ролик конвейерный 500 мм', 4, 3, 'Труба бесшовная 70×4 мм', 'кг', 2, 154, 2.47, 'Подшипник 6203', 'шт.', 5, 225, 2),
('Ролик конвейерный 600 мм', 4, 3, 'Труба бесшовная 76×4 мм', 'кг', 2, 154, 3.055, 'Подшипник 6203', 'шт.', 5, 225, 2),
('Хомут трубный DN 32', 3, 3, 'Полоса стальная 20×2 мм', 'кг', 2, 108, 0.18, 'Болт М8', 'шт.', 3, 6, 2),
('Хомут трубный DN 50', 3, 3, 'Полоса стальная 25×2 мм', 'кг', 2, 108, 0.261, 'Болт М8', 'шт.', 3, 6, 2),
('Хомут трубный DN 65', 3, 3, 'Полоса стальная 30×3 мм', 'кг', 2, 108, 0.342, 'Болт М8', 'шт.', 3, 6, 2),
('Хомут трубный DN 100', 3, 3, 'Полоса стальная 40×3 мм', 'кг', 2, 108, 0.423, 'Болт М8', 'шт.', 3, 6, 2),
('Щит защитный 300 мм', 6, 4, 'Листовая сталь', 'кг', 2, 95, 2.0, 'Грунтовка', 'кг', 4, 320, 0.1),
('Щит защитный 450 мм', 6, 4, 'Листовая сталь', 'кг', 2, 95, 2.9, 'Грунтовка', 'кг', 4, 320, 0.125),
('Щит защитный 600 мм', 6, 4, 'Листовая сталь', 'кг', 2, 95, 3.8, 'Грунтовка', 'кг', 4, 320, 0.15),
('Щит защитный 750 мм', 6, 4, 'Листовая сталь', 'кг', 2, 95, 4.7, 'Грунтовка', 'кг', 4, 320, 0.175),
('Кронштейн опорный 80 мм', 3, 6, 'Листовая сталь', 'кг', 2, 95, 0.5, 'Болт М8', 'шт.', 3, 6, 2),
('Кронштейн опорный 100 мм', 3, 6, 'Листовая сталь', 'кг', 2, 95, 0.725, 'Болт М8', 'шт.', 3, 6, 2),
('Кронштейн опорный 120 мм', 3, 6, 'Листовая сталь', 'кг', 2, 95, 0.95, 'Болт М8', 'шт.', 3, 6, 2),
('Кронштейн опорный 160 мм', 3, 6, 'Листовая сталь', 'кг', 2, 95, 1.175, 'Болт М8', 'шт.', 3, 6, 2);
 INSERT INTO materials(name,unit,category_id,storage_condition_id,unit_price)
 SELECT m,u,c,CASE WHEN c=4 THEN 3 WHEN c=6 THEN 6 WHEN u='л' THEN 4 WHEN u='шт.' THEN 5 ELSE 2 END,cost
 FROM (SELECT raw,raw_unit,raw_cat,price FROM catalog_seed UNION
       SELECT part,part_unit,part_cat,part_price FROM catalog_seed) x(m,u,c,cost)
 ON CONFLICT(name) DO NOTHING;
 INSERT INTO products(name,category_id) SELECT title,category FROM catalog_seed ORDER BY title;
 INSERT INTO product_materials(product_id,material_id,quantity_per_unit,updated_by)
 SELECT p.id,m.id,q,(SELECT id FROM employees WHERE username='i_pavlov')
 FROM catalog_seed c JOIN products p ON p.name=c.title
 CROSS JOIN LATERAL (VALUES(c.raw,c.qty),(c.part,c.part_qty)) s(mat,q)
 JOIN materials m ON m.name=s.mat;

 -- Два прихода на материал, до запуска первых партий.
 INSERT INTO material_movements(material_id,kind,quantity,unit_price,moved_at)
 SELECT m.id,'RECEIPT',
 CASE WHEN m.unit='шт.' THEN 1500 WHEN m.unit='л' THEN 80 WHEN m.category_id<>2 THEN 60
      WHEN m.name='Листовая сталь' THEN 3500 ELSE 850 END,
 round(m.unit_price*(1-discount),2),base_day-days+time '09:30'+m.id*interval '3 minutes'
 FROM materials m CROSS JOIN (VALUES(190,0.04),(170,0.00)) t(days,discount)
 ORDER BY days DESC,m.id;
 IF NOT EXISTS(SELECT FROM material_movements WHERE material_id=(SELECT id FROM materials WHERE name='Листовая сталь') AND quantity=5000) THEN
  INSERT INTO material_movements(material_id,kind,quantity,unit_price)
  SELECT id,'RECEIPT',CASE name WHEN 'Листовая сталь' THEN 5000 WHEN 'Грунтовка' THEN 200 ELSE 10000 END,unit_price
  FROM materials WHERE name IN ('Листовая сталь','Грунтовка','Болт М8');
 END IF;

 -- Только на время импорта: воспроизводим даты событий вместо времени выполнения SQL.
 -- Штатные проверки переходов, аудит и контроль склада остаются активными.
 CREATE FUNCTION seed_event_clock() RETURNS trigger LANGUAGE plpgsql AS $clock$
 DECLARE event_time timestamptz := current_setting('seed.event_time')::timestamptz;
 BEGIN
  IF TG_TABLE_NAME='production_orders' THEN
   IF NEW.status='IN_PROGRESS' THEN NEW.started_at=event_time;
   ELSE NEW.completed_at=event_time; END IF;
  ELSIF TG_TABLE_NAME='material_movements' THEN NEW.moved_at=event_time;
  ELSE NEW.changed_at=event_time; END IF;
  RETURN NEW;
 END $clock$;
 CREATE TRIGGER zz_seed_clock BEFORE UPDATE ON production_orders FOR EACH ROW EXECUTE FUNCTION seed_event_clock();
 CREATE TRIGGER zz_seed_clock BEFORE INSERT ON material_movements FOR EACH ROW EXECUTE FUNCTION seed_event_clock();
 CREATE TRIGGER zz_seed_clock BEFORE INSERT ON order_status_history FOR EACH ROW EXECUTE FUNCTION seed_event_clock();

 CREATE TEMP TABLE seed_plan ON COMMIT DROP AS
 SELECT row_number() OVER(ORDER BY pr.id) AS seq,pr.id,coalesce(c.typ,CASE WHEN pr.name='Корпус редуктора' THEN 2 ELSE 3 END) AS typ
 FROM products pr LEFT JOIN catalog_seed c ON c.title=pr.name
 WHERE pr.name NOT IN ('Щит защитный 750 мм','Вал приводной 40 мм','Фланец DN 80');
 FOR i IN 1..155 LOOP
  SELECT * INTO STRICT r FROM seed_plan WHERE seq=1+((i*17)%47);
  p:=r.id;
  SELECT id INTO STRICT w FROM workshops WHERE type_id=r.typ ORDER BY id OFFSET ((i/3+i%7)%5) LIMIT 1;
  SELECT id INTO STRICT author FROM employees ORDER BY id OFFSET ((i*13)%46) LIMIT 1;
  ts:=(base_day-CASE WHEN i<=100 THEN 165-((i-1)*143/100)
                     WHEN i<=130 THEN 19-(i-101)/2 ELSE 9-(i-131)/3 END)
       +time '08:00'+((i*71)%480)*interval '1 minute';
  PERFORM set_config('seed.event_time',ts::text,true);
  INSERT INTO production_orders(product_id,workshop_id,author_id,request_key,quantity,due_date,created_at)
  VALUES(p,w,CASE WHEN i%19<>0 THEN author END,CASE WHEN i%9<>0 THEN gen_random_uuid() END,
         4+(i*11)%37,ts::date+4+(i*7)%13,ts) RETURNING id INTO o;
  IF i<=130 THEN
   ts:=ts+(1+i%3)*interval '1 day'+interval '30 minutes';
   PERFORM set_config('seed.event_time',ts::text,true);
   PERFORM start_production(o);
  END IF;
  IF i<=100 THEN
   ts:=ts+(2+i%8)*interval '1 day'+interval '1 hour';
   PERFORM set_config('seed.event_time',ts::text,true);
   UPDATE production_orders SET status='DONE' WHERE id=o;
  END IF;
  IF i%5<>0 THEN
   doc:=CASE WHEN i<=100 AND i%4=0 THEN 'QUALITY_REPORT' WHEN i%7=0 THEN 'ASSEMBLY'
             WHEN i%3=0 THEN 'SPEC' WHEN i%2=0 THEN 'DRAWING' ELSE 'TECH_CARD' END;
   INSERT INTO order_attachments(order_id,filename,media_type,storage_key,uploaded_by,attachment_type)
   VALUES(o,format('%s_%s.pdf',lower(doc),lpad(o::text,5,'0')),'application/pdf',gen_random_uuid(),author,doc);
  END IF;
 END LOOP;
 DROP TRIGGER zz_seed_clock ON production_orders;
 DROP TRIGGER zz_seed_clock ON material_movements;
 DROP TRIGGER zz_seed_clock ON order_status_history;
 DROP FUNCTION seed_event_clock();

 IF EXISTS(SELECT FROM material_stocks s JOIN material_movements m USING(material_id)
   GROUP BY s.material_id,s.balance HAVING s.balance<>sum(CASE WHEN kind='ISSUE' THEN -quantity ELSE quantity END))
 OR EXISTS(SELECT FROM production_orders po JOIN order_status_history h ON po.id=h.order_id
   WHERE changed_at IS DISTINCT FROM CASE new_status WHEN 'NEW' THEN created_at WHEN 'IN_PROGRESS' THEN started_at ELSE completed_at END)
 OR EXISTS(SELECT FROM production_orders WHERE created_at>now() OR started_at>now() OR completed_at>now())
 THEN RAISE EXCEPTION 'Ошибка сверки склада или хронологии'; END IF;
 FOR r IN SELECT tablename FROM pg_tables WHERE schemaname='public' ORDER BY 1 LOOP
  EXECUTE format('SELECT count(*) FROM public.%I',r.tablename) INTO n;
  RAISE NOTICE '%: %',r.tablename,n;
  total:=total+n;
 END LOOP;
 IF total NOT BETWEEN 1000 AND 1500 THEN RAISE EXCEPTION 'Проверьте объём данных: %',total; END IF;
 RAISE NOTICE 'Всего строк: %',total;
END $load$;
