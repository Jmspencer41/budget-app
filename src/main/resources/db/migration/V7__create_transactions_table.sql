-- Stores ("where it was from") belong to one budget, so each household keeps its own list.
-- name is what people see ("Wal-Mart"). name_key is only for matching: lowercase, letters and
-- digits only, so "Wal-Mart", "walmart", and "Wal Mart" are all the same store (key "walmart").
CREATE TABLE merchants (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    budget_id UUID NOT NULL REFERENCES budgets(id) ON DELETE CASCADE,
    name VARCHAR(100) NOT NULL,
    name_key VARCHAR(100) NOT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT now(),
    CONSTRAINT ux_merchants_budget_name_key UNIQUE (budget_id, name_key)
);

-- merchant_id is optional. Deleting a store later keeps its transactions (SET NULL).
CREATE TABLE transactions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    category_id UUID NOT NULL REFERENCES categories(id),
    user_id UUID NOT NULL REFERENCES users(id),
    merchant_id UUID REFERENCES merchants(id) ON DELETE SET NULL,
    description VARCHAR(255),
    amount_cents BIGINT NOT NULL,
    transaction_date DATE NOT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT now()
);
CREATE INDEX idx_transactions_category_date ON transactions (category_id, transaction_date);
CREATE INDEX idx_transactions_merchant ON transactions (merchant_id);
