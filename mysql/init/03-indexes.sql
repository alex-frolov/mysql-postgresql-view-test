-- Индексы добавляем ПОСЛЕ сида (быстрее и реалистичнее для загрузки)
USE bench;

ALTER TABLE orders
  ADD INDEX idx_orders_created (created_at),
  ADD INDEX idx_orders_merchant_created (merchant_id, created_at),
  ADD INDEX idx_orders_status (status);

ALTER TABLE order_items
  ADD INDEX idx_items_order (order_id);

ALTER TABLE payments
  ADD INDEX idx_payments_order (order_id),
  ADD INDEX idx_payments_created (created_at);
