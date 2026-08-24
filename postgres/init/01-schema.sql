-- Схема бенчмарка «VIEW в MySQL и PostgreSQL» (домен: заказы/платежи)
CREATE TABLE merchants (
  id         SERIAL PRIMARY KEY,
  name       VARCHAR(120) NOT NULL,
  country    CHAR(2) NOT NULL
);

CREATE TABLE customers (
  id          SERIAL PRIMARY KEY,
  email_hash  CHAR(32) NOT NULL,
  country     CHAR(2) NOT NULL,
  created_at  TIMESTAMP NOT NULL
);

CREATE TABLE orders (
  id           BIGSERIAL PRIMARY KEY,
  customer_id  INTEGER NOT NULL,
  merchant_id  INTEGER NOT NULL,
  status       VARCHAR(16) NOT NULL,
  amount_total NUMERIC(12,2) NOT NULL,
  currency     CHAR(3) NOT NULL,
  created_at   TIMESTAMP NOT NULL
);

CREATE TABLE order_items (
  id        BIGSERIAL PRIMARY KEY,
  order_id  BIGINT NOT NULL,
  sku       VARCHAR(24) NOT NULL,
  qty       SMALLINT NOT NULL,
  price     NUMERIC(10,2) NOT NULL
);

CREATE TABLE payments (
  id          BIGSERIAL PRIMARY KEY,
  order_id    BIGINT NOT NULL,
  status      VARCHAR(16) NOT NULL,
  amount      NUMERIC(12,2) NOT NULL,
  provider    VARCHAR(24) NOT NULL,
  created_at  TIMESTAMP NOT NULL
);
