CREATE TABLE IF NOT EXISTS prompts (
    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(100) NOT NULL CHECK (length(trim(name)) > 0),
    category VARCHAR(30) NOT NULL CHECK (category IN ('Coding', 'Data Science', 'NLP', 'Agents', 'Other')),
    version VARCHAR(20) NOT NULL CHECK (length(trim(version)) > 0),
    content TEXT NOT NULL CHECK (length(trim(content)) BETWEEN 1 AND 5000),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
