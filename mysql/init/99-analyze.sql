USE bench;

ANALYZE TABLE merchants;
ANALYZE TABLE customers;
ANALYZE TABLE orders;
ANALYZE TABLE order_items;
ANALYZE TABLE payments;

SELECT 'seed done' AS marker,
       (SELECT COUNT(*) FROM orders)      AS orders_cnt,
       (SELECT COUNT(*) FROM order_items) AS items_cnt,
       (SELECT COUNT(*) FROM payments)    AS payments_cnt;
