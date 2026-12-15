-- Для нового заказа используем текущие цены, после запуска — фактические списания.
CREATE FUNCTION calculate_order_cost(p_id bigint) RETURNS numeric
LANGUAGE sql STABLE AS $$
 SELECT CASE WHEN o.status='NEW' THEN
  (SELECT round(sum(pm.quantity_per_unit*m.unit_price)*o.quantity,2)
   FROM product_materials pm JOIN materials m ON m.id=pm.material_id WHERE pm.product_id=o.product_id)
 ELSE (SELECT round(sum(quantity*unit_price),2) FROM material_movements WHERE order_id=o.id)
 END FROM production_orders o WHERE o.id=p_id
$$;

-- Обе даты включительно, по дате создания заказа.
CREATE FUNCTION get_workshop_report(p_from date,p_to date)
RETURNS TABLE(workshop text,orders bigint,finished bigint,material_cost numeric)
LANGUAGE sql STABLE AS $$
 SELECT w.name,count(o.id),count(*) FILTER(WHERE o.status='DONE'),
 coalesce(sum(calculate_order_cost(o.id)) FILTER(WHERE o.started_at IS NOT NULL),0)
 FROM workshops w LEFT JOIN production_orders o ON o.workshop_id=w.id
 AND o.created_at>=p_from AND o.created_at<p_to+1 GROUP BY w.id ORDER BY w.name
$$;

CREATE FUNCTION start_production(p_id bigint) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 UPDATE production_orders SET status='IN_PROGRESS' WHERE id=p_id AND status='NEW';
 IF NOT FOUND THEN RAISE EXCEPTION 'Заказ % отсутствует или уже запущен',p_id; END IF;
END $$;
