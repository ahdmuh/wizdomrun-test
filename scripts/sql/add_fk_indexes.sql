-- Index experiment, after: foreign keys the app filters on (WizdomRun has none)
CREATE INDEX IF NOT EXISTS ix_questions_campaign ON questions ("campaignID");
CREATE INDEX IF NOT EXISTS ix_answers_question ON answers ("questionID");
CREATE INDEX IF NOT EXISTS ix_campaign_user ON campaign ("userID");
CREATE INDEX IF NOT EXISTS ix_achievements_campaign ON achievements ("campaignID");
CREATE INDEX IF NOT EXISTS ix_player_character_user ON player_character ("userID");
ANALYZE;
