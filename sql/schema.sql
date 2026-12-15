
CREATE TABLE product_categories (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE
);

INSERT INTO product_categories (id, name) VALUES
    (1, 'Без категории'), (2, 'Корпусные детали'),
    (3, 'Крепёжные изделия'), (4, 'Сборочные узлы');

CREATE TABLE workshop_types (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE
);

INSERT INTO workshop_types (id, name) VALUES
    (1, 'Тип не задан'), (2, 'Механическая обработка'),
    (3, 'Сборка'), (4, 'Окраска');

CREATE TABLE material_units (
    code TEXT PRIMARY KEY,
    name TEXT NOT NULL UNIQUE
);

INSERT INTO material_units (code, name) VALUES
    ('кг', 'Килограммы'), ('шт.', 'Штуки'), ('м', 'Метры'),
    ('м²', 'Квадратные метры'), ('л', 'Литры');

CREATE TABLE products (
    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL UNIQUE,
    category_id INTEGER NOT NULL DEFAULT 1 REFERENCES product_categories(id)
);

CREATE TABLE workshops (
    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL UNIQUE,
    type_id INTEGER NOT NULL DEFAULT 1 REFERENCES workshop_types(id)
);

CREATE TABLE employees (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username TEXT NOT NULL UNIQUE CHECK (username ~ '^[a-z0-9_]{3,32}$'),
    password_hash TEXT NOT NULL,
    role TEXT NOT NULL DEFAULT 'EMPLOYEE' CHECK (role IN ('EMPLOYEE', 'ADMIN'))
);

CREATE TABLE production_orders (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id INTEGER NOT NULL REFERENCES products(id),
    workshop_id INTEGER NOT NULL REFERENCES workshops(id),
    author_id BIGINT REFERENCES employees(id),
    request_key UUID,
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    due_date DATE NOT NULL,
    status TEXT NOT NULL DEFAULT 'NEW' CHECK (status IN ('NEW', 'IN_PROGRESS', 'DONE'))
);

CREATE UNIQUE INDEX production_orders_request_key_uq
    ON production_orders (author_id, request_key);

INSERT INTO products (name, category_id) VALUES ('Корпус редуктора', 2), ('Монтажный кронштейн', 3);
INSERT INTO workshops (name, type_id) VALUES ('Механический цех', 2), ('Сборочный цех', 3);

CREATE TABLE material_categories (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE
);

INSERT INTO material_categories (id, name) VALUES
    (1, 'Без категории'), (2, 'Металлопрокат'),
    (3, 'Крепёж'), (4, 'Лакокрасочные материалы');

CREATE TABLE storage_conditions (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL UNIQUE
);

INSERT INTO storage_conditions (id, name) VALUES
    (1, 'Условия не указаны'), (2, 'Сухой склад'),
    (3, 'Вентилируемое помещение'), (4, 'Температурный контроль');

CREATE TABLE materials (
    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL UNIQUE,
    unit TEXT NOT NULL CONSTRAINT materials_unit_fk REFERENCES material_units(code),
    category_id INTEGER NOT NULL DEFAULT 1 REFERENCES material_categories(id),
    storage_condition_id INTEGER NOT NULL DEFAULT 1 REFERENCES storage_conditions(id)
);

CREATE TABLE product_materials (
    product_id INTEGER NOT NULL REFERENCES products(id) ON DELETE CASCADE,
    material_id INTEGER NOT NULL REFERENCES materials(id),
    updated_by BIGINT REFERENCES employees(id),
    quantity_per_unit NUMERIC(12, 3) NOT NULL CHECK (quantity_per_unit > 0),
    PRIMARY KEY (product_id, material_id)
);

CREATE TABLE attachment_types (
    code TEXT PRIMARY KEY,
    label TEXT NOT NULL UNIQUE
);

INSERT INTO attachment_types (code, label) VALUES
    ('TECH_CARD', 'Технологическая карта'),
    ('DRAWING', 'Чертёж'),
    ('QUALITY_REPORT', 'Протокол контроля');

CREATE TABLE order_attachments (
    order_id BIGINT PRIMARY KEY REFERENCES production_orders(id) ON DELETE CASCADE,
    filename TEXT NOT NULL CHECK (length(filename) BETWEEN 1 AND 160),
    media_type TEXT NOT NULL CHECK (media_type IN ('application/pdf', 'image/png', 'image/jpeg')),
    storage_key UUID NOT NULL UNIQUE,
    uploaded_by BIGINT REFERENCES employees(id),
    attachment_type TEXT NOT NULL DEFAULT 'TECH_CARD' REFERENCES attachment_types(code)
);

INSERT INTO materials (name, unit, category_id)
VALUES ('Листовая сталь', 'кг', 2), ('Грунтовка', 'кг', 4), ('Болт М8', 'шт.', 3);

INSERT INTO product_materials (product_id, material_id, quantity_per_unit)
SELECT p.id, m.id, recipe.quantity
FROM (VALUES
    ('Корпус редуктора', 'Листовая сталь', 2.500),
    ('Корпус редуктора', 'Грунтовка', 0.125),
    ('Монтажный кронштейн', 'Листовая сталь', 0.750),
    ('Монтажный кронштейн', 'Болт М8', 2.000)
) AS recipe(product_name, material_name, quantity)
JOIN products p ON p.name = recipe.product_name
JOIN materials m ON m.name = recipe.material_name;

ALTER TABLE materials ADD COLUMN unit_price numeric(14,2) NOT NULL DEFAULT 0
 CHECK (unit_price >= 0 AND unit_price < 'Infinity');
UPDATE materials SET unit_price=CASE name WHEN 'Листовая сталь' THEN 95 WHEN 'Грунтовка' THEN 320 WHEN 'Болт М8' THEN 6 ELSE 0 END;
ALTER TABLE materials ALTER COLUMN unit_price DROP DEFAULT;
ALTER TABLE product_materials ADD CHECK (quantity_per_unit < 'Infinity');
ALTER TABLE production_orders
 ADD COLUMN created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 ADD COLUMN started_at timestamptz,
 ADD COLUMN completed_at timestamptz,
 ADD CHECK (due_date >= created_at::date),
 ADD CHECK (started_at IS NULL OR started_at >= created_at),
 ADD CHECK (completed_at IS NULL OR completed_at >= started_at),
 ADD CHECK ((status='NEW' AND started_at IS NULL AND completed_at IS NULL)
 OR (status='IN_PROGRESS' AND started_at IS NOT NULL AND completed_at IS NULL)
 OR (status='DONE' AND started_at IS NOT NULL AND completed_at IS NOT NULL));

CREATE TABLE material_stocks (
 material_id integer PRIMARY KEY REFERENCES materials ON DELETE RESTRICT ON UPDATE RESTRICT,
 balance numeric(24,3) NOT NULL DEFAULT 0 CHECK (balance >= 0 AND balance < 'Infinity')
);
CREATE TABLE material_movements (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 material_id integer NOT NULL REFERENCES materials ON DELETE RESTRICT ON UPDATE RESTRICT,
 order_id bigint REFERENCES production_orders ON DELETE RESTRICT ON UPDATE RESTRICT,
 kind text NOT NULL CHECK (kind IN ('RECEIPT','ISSUE')),
 quantity numeric(24,3) NOT NULL CHECK (quantity > 0 AND quantity < 'Infinity'),
 unit_price numeric(14,2) NOT NULL CHECK (unit_price >= 0 AND unit_price < 'Infinity'),
 moved_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK ((kind='ISSUE') = (order_id IS NOT NULL)),
 UNIQUE(order_id,material_id)
);
CREATE TABLE order_status_history (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 order_id bigint NOT NULL REFERENCES production_orders ON DELETE RESTRICT ON UPDATE RESTRICT,
 old_status text, new_status text NOT NULL,
 changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 changed_by name NOT NULL DEFAULT session_user,
 UNIQUE(order_id,new_status),
 CHECK ((old_status IS NULL AND new_status='NEW') OR
 (old_status IS NOT NULL AND (old_status,new_status) IN (('NEW','IN_PROGRESS'),('IN_PROGRESS','DONE'))))
);
CREATE INDEX movement_dates ON material_movements(material_id,moved_at);
CREATE INDEX order_schedule ON production_orders(workshop_id,due_date);
CREATE INDEX order_product ON production_orders(product_id);
INSERT INTO material_stocks(material_id) SELECT id FROM materials;
