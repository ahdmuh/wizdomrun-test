-- Synthetic data for the DB-scale runs, via scripts/seed.sh (:users, :campaigns, :q)
-- Deterministic ids so Locust can pick valid ones: campaign c belongs to user u{c % users}

\timing on
SET synchronous_commit = off;

INSERT INTO users ("userID", "screenName")
SELECT 'u' || g, 'user' || g
FROM generate_series(0, :users - 1) AS g;

INSERT INTO campaign ("campaignID", "userID", title, "campaignLength", "currLevel", "remainingTries")
SELECT g, 'u' || (g % :users), 'seed-campaign-' || g, 'quest', 1 + (g % 3), 3
FROM generate_series(1, :campaigns) AS g;

INSERT INTO player_stats ("campaignID", attack, hp, mana, affinity)
SELECT g, 1.0, 100, 0, (ARRAY['fire', 'earth', 'water', 'air'])[1 + g % 4]::"playerClass"
FROM generate_series(1, :campaigns) AS g;

-- Question k of campaign c is (c-1)*q + k, split into thirds by difficulty
INSERT INTO questions ("questionID", "campaignID", difficulty, "questionStr", "gotCorrect", "wrongAttempts")
SELECT (c - 1) * :q + k,
       c,
       (ARRAY['easy', 'medium', 'hard'])[1 + ((k - 1) * 3) / :q]::question_difficulty,
       'Seed question ' || k || ' for campaign ' || c || ': which statement about the notes is correct?',
       false,
       0
FROM generate_series(1, :campaigns) AS c, generate_series(1, :q) AS k;

-- Answer a of question n is (n-1)*4 + a; answer 1 is correct
INSERT INTO answers ("answerID", "questionID", "answerStr", "isCorrect")
SELECT (n - 1) * 4 + a, n, 'Answer option ' || a || ' for question ' || n, a = 1
FROM generate_series(1, :campaigns * :q) AS n, generate_series(1, 4) AS a;

-- Keep app inserts from colliding with seeded ids
SELECT setval(pg_get_serial_sequence('campaign', 'campaignID'), :campaigns);
SELECT setval(pg_get_serial_sequence('questions', 'questionID'), :campaigns * :q);
SELECT setval(pg_get_serial_sequence('answers', 'answerID'), :campaigns * :q * 4);

ANALYZE;

SELECT 'users' AS tbl, count(*) FROM users
UNION ALL SELECT 'campaign', count(*) FROM campaign
UNION ALL SELECT 'questions', count(*) FROM questions
UNION ALL SELECT 'answers', count(*) FROM answers;
