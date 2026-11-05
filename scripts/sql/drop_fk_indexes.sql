-- "Before" condition for the index experiment: the schema exactly as WizdomRun ships it.
DROP INDEX IF EXISTS ix_questions_campaign;
DROP INDEX IF EXISTS ix_answers_question;
DROP INDEX IF EXISTS ix_campaign_user;
DROP INDEX IF EXISTS ix_achievements_campaign;
DROP INDEX IF EXISTS ix_player_character_user;
ANALYZE;
