-- Индексы после сида (зеркалит mysql/init/03-indexes.sql)
CREATE INDEX idx_orders_created ON orders (created_at);
CREATE INDEX idx_orders_merchant_created ON orders (merchant_id, created_at);
CREATE INDEX idx_orders_status ON orders (status);
CREATE INDEX idx_items_order ON order_items (order_id);
CREATE INDEX idx_payments_order ON payments (order_id);
CREATE INDEX idx_payments_created ON payments (created_at);
