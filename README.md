# Производственное предприятие

Обновление уже установлено в production_enterprise_db на PostgreSQL 18. Повторно запускать установку там не нужно.
Для воспроизведения на пустой учебной базе из каталога sql выполните

    psql -X -v ON_ERROR_STOP=1 -1 -d имя_пустой_базы -f schema.sql -f functions.sql -f triggers.sql -f data.sql
    psql -X -v ON_ERROR_STOP=1 -d имя_пустой_базы -f tests.sql

Тест рассчитан на исходные учебные цены и остатки. Изменения откатываются, номера последовательностей могут пропускаться.
before.dump — копия исходной базы в формате pg_dump custom до обновления. Храните отдельно от публичного репозитория.

## Правила работы

Цены в рублях за единицу материала. Поступление регистрируется через INSERT в material_movements с kind='RECEIPT', material_id, quantity и unit_price. Текущая расчётная цена задаётся в materials.unit_price отдельно. Склад один.
Новый заказ получает статус NEW. SELECT start_production(1) запускает заказ с номером 1 при достаточном запасе. UPDATE production_orders SET status='DONE' WHERE id=1 завершает его.
История фиксирует пользователя PostgreSQL. Отмена и возвраты пока не предусмотрены.
SELECT calculate_order_cost(1) возвращает стоимость материалов, без труда и накладных расходов. До запуска при отсутствии норм результат NULL.
SELECT * FROM get_workshop_report(current_date,current_date) показывает заказы, созданные сегодня, и стоимость списанного на них сырья.
