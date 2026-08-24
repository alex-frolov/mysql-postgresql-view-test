-- Схема бенчмарка «VIEW в MySQL и PostgreSQL» (домен: заказы/платежи)
USE bench;

CREATE TABLE merchants (
  id         INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  name       VARCHAR(120) NOT NULL,
  country    CHAR(2) NOT NULL
) ENGINE = InnoDB;

CREATE TABLE customers (
  id          INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  email_hash  CHAR(32) NOT NULL,
  country     CHAR(2) NOT NULL,
  created_at  DATETIME NOT NULL
) ENGINE = InnoDB;

CREATE TABLE orders (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  customer_id  INT UNSIGNED NOT NULL,
  merchant_id  INT UNSIGNED NOT NULL,
  status       VARCHAR(16) NOT NULL,
  amount_total DECIMAL(12,2) NOT NULL,
  currency     CHAR(3) NOT NULL,
  created_at   DATETIME NOT NULL
) ENGINE = InnoDB;

CREATE TABLE order_items (
  id        BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  order_id  BIGINT UNSIGNED NOT NULL,
  sku       VARCHAR(24) NOT NULL,
  qty       SMALLINT UNSIGNED NOT NULL,
  price     DECIMAL(10,2) NOT NULL
) ENGINE = InnoDB;

CREATE TABLE payments (
  id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  order_id    BIGINT UNSIGNED NOT NULL,
  status      VARCHAR(16) NOT NULL,
  amount      DECIMAL(12,2) NOT NULL,
  provider    VARCHAR(24) NOT NULL,
  created_at  DATETIME NOT NULL
) ENGINE = InnoDB;
