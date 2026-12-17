-- PostgreSQL 18. Выполнять после загрузки данных. Даты отчётов по Москве.
-- Представление для запроса 18. В работе и после завершения учитываются фактические списания.
CREATE OR REPLACE VIEW public.v_order_summary AS
SELECT o.id, p.name AS product, w.name AS workshop, e.username AS author,
       o.quantity, o.status, o.due_date, calculate_order_cost(o.id) AS cost_rub
FROM production_orders o
JOIN products p ON p.id=o.product_id
JOIN workshops w ON w.id=o.workshop_id
LEFT JOIN employees e ON e.id=o.author_id;

-- 01. Какие десять новых заказов нужно запустить в первую очередь?
SELECT id, quantity, due_date
FROM production_orders
WHERE status='NEW'
ORDER BY due_date, id LIMIT 10;

-- 02. Какие изделия сейчас в работе и кто оформил заказ?
SELECT o.id, p.name AS product, w.name AS workshop, e.username AS author, o.due_date
FROM production_orders o
INNER JOIN products p ON p.id=o.product_id
INNER JOIN workshops w ON w.id=o.workshop_id
LEFT JOIN employees e ON e.id=o.author_id
WHERE o.status='IN_PROGRESS'
ORDER BY o.due_date, o.id;

-- 03. Какие материалы и в каком количестве нужны на один корпус редуктора?
SELECT p.name AS product, m.name AS material, pm.quantity_per_unit, m.unit,
       round(pm.quantity_per_unit*m.unit_price,2) AS cost_rub
FROM products p
INNER JOIN product_materials pm ON pm.product_id=p.id
INNER JOIN materials m ON m.id=pm.material_id
WHERE p.name='Корпус редуктора'
ORDER BY m.name;

-- 04. Какие цеха ещё не получили ни одного заказа?
SELECT w.id, w.name
FROM workshops w LEFT JOIN production_orders o ON o.workshop_id=w.id
WHERE o.id IS NULL ORDER BY w.id;

-- 05. Кто из сотрудников ещё не оформлял заказы?
SELECT e.username, e.role FROM employees e
WHERE NOT EXISTS (SELECT 1 FROM production_orders o WHERE o.author_id=e.id)
ORDER BY e.username;

-- 06. Какие цеха ведут одновременно не менее двух заказов?
SELECT w.name, count(*) AS active_orders, sum(o.quantity) AS units
FROM workshops w JOIN production_orders o ON o.workshop_id=w.id
WHERE o.status='IN_PROGRESS'
GROUP BY w.id HAVING count(*)>=2
ORDER BY active_orders DESC, w.name;

-- 07. Какие изделия заказывали не менее трёх раз суммарно на 70 штук и более?
SELECT p.name, count(*) AS orders, sum(o.quantity) AS units
FROM products p JOIN production_orders o ON o.product_id=p.id
GROUP BY p.id HAVING count(*)>=3 AND sum(o.quantity)>=70
ORDER BY units DESC, p.name;

-- 08. Какие десять материалов дороже всего обошлись производству?
SELECT m.name, sum(mm.quantity) AS used, m.unit,
       round(sum(mm.quantity*mm.unit_price),2) AS cost_rub
FROM material_movements mm JOIN materials m ON m.id=mm.material_id
WHERE mm.kind='ISSUE'
GROUP BY m.id ORDER BY cost_rub DESC, m.name LIMIT 10;

-- 09. По каким материалам запас после запуска всех новых заказов будет минимальным?
WITH demand AS (
 SELECT pm.material_id, sum(pm.quantity_per_unit*o.quantity) AS needed
 FROM production_orders o JOIN product_materials pm ON pm.product_id=o.product_id
 WHERE o.status='NEW' GROUP BY pm.material_id
)
SELECT m.name, m.unit, s.balance, d.needed, s.balance-d.needed AS remaining,
       round(100*d.needed/nullif(s.balance,0),1) AS demand_pct,
       greatest(d.needed-s.balance,0) AS buy_qty
FROM demand d JOIN materials m ON m.id=d.material_id
JOIN material_stocks s USING(material_id)
ORDER BY demand_pct DESC NULLS FIRST, m.name;

-- 10. У каких завершённых заказов затраты на материалы выше среднего?
WITH costs AS (
 SELECT o.id, sum(mm.quantity*mm.unit_price) AS amount
 FROM production_orders o JOIN material_movements mm ON mm.order_id=o.id
 WHERE o.status='DONE' AND mm.kind='ISSUE' GROUP BY o.id
)
SELECT id, round(amount,2) AS cost_rub FROM costs
WHERE amount>(SELECT avg(amount) FROM costs)
ORDER BY amount DESC, id;

-- 11. Как распределяются места сотрудников по числу оформленных заказов?
SELECT e.username, count(*) AS orders,
       rank() OVER (ORDER BY count(*) DESC) AS place
FROM employees e JOIN production_orders o ON o.author_id=e.id
GROUP BY e.id ORDER BY place, e.username;

-- 12. Сколько изделий выпущено по месяцам и нарастающим итогом?
WITH output AS (
 SELECT date_trunc('month',completed_at AT TIME ZONE 'Europe/Moscow')::date AS month_start,
        count(*) AS orders, sum(quantity) AS units
 FROM production_orders WHERE status='DONE' GROUP BY 1
)
SELECT month_start, orders, units,
       sum(units) OVER (ORDER BY month_start ROWS UNBOUNDED PRECEDING) AS total_units
FROM output ORDER BY month_start;

-- 13. Какие изделия из каталога ещё ни разу не заказывали?
SELECT id, name FROM products
EXCEPT
SELECT p.id, p.name FROM products p JOIN production_orders o ON o.product_id=p.id
ORDER BY name;

-- 14. Какие заказы просрочены и насколько срочно требуется вмешательство?
WITH late AS (
 SELECT id, status, (current_timestamp AT TIME ZONE 'Europe/Moscow')::date-due_date AS days_late
 FROM production_orders WHERE status<>'DONE'
)
SELECT concat('ЗК-',lpad(id::text,greatest(5,length(id::text)),'0')) AS order_code,
       status, days_late,
       CASE WHEN days_late>=7 THEN 'Неделя и более'
            WHEN days_late>=3 THEN 'От 3 до 6 дней' ELSE 'До 2 дней' END AS delay
FROM late WHERE days_late>0 ORDER BY days_late DESC, id;

-- 15. Какова доля выполненных заказов по каждому цеху, включая цеха без заказов?
SELECT w.name, count(o.id) AS orders, count(*) FILTER (WHERE o.status='DONE') AS done,
       round(100.0*count(*) FILTER (WHERE o.status='DONE')/nullif(count(o.id),0),1) AS done_pct
FROM workshops w LEFT JOIN production_orders o ON o.workshop_id=w.id
GROUP BY w.id ORDER BY done_pct DESC NULLS LAST, w.name;

-- 16. Какие завершённые заказы остались без протокола контроля качества?
SELECT o.id, p.name, (o.completed_at AT TIME ZONE 'Europe/Moscow')::date AS finished
FROM production_orders o JOIN products p ON p.id=o.product_id
WHERE o.status='DONE' AND NOT EXISTS (
 SELECT 1 FROM order_attachments a WHERE a.order_id=o.id AND a.attachment_type='QUALITY_REPORT'
)
ORDER BY finished, o.id;

-- 17. Сколько времени в среднем проходит от запуска до завершения по журналу цеха?
WITH cycles AS (
 SELECT order_id, max(changed_at) FILTER (WHERE new_status='DONE')
                 -max(changed_at) FILTER (WHERE new_status='IN_PROGRESS') AS duration
 FROM order_status_history GROUP BY order_id
)
SELECT w.name, count(*) AS completed,
       round(avg(extract(epoch FROM c.duration))/3600,1) AS avg_hours
FROM cycles c JOIN production_orders o ON o.id=c.order_id
JOIN workshops w ON w.id=o.workshop_id
WHERE c.duration IS NOT NULL GROUP BY w.id ORDER BY avg_hours DESC, w.name;

-- 18. Какие новые заказы требуют наибольших плановых затрат на материалы?
SELECT id, product, workshop, author, quantity, due_date, cost_rub
FROM public.v_order_summary WHERE status='NEW'
ORDER BY cost_rub DESC NULLS LAST, id LIMIT 10;
