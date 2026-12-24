CREATE TABLE IF NOT EXISTS deployments (
  id SERIAL PRIMARY KEY,
  application VARCHAR(100) NOT NULL,
  environment VARCHAR(50) NOT NULL,
  status VARCHAR(50) NOT NULL
);
INSERT INTO deployments (application, environment, status)
VALUES ('aws-cloud-dashboard', 'dev', 'success');
