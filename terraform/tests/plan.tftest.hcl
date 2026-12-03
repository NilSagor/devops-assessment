mock_provider "aws" {
  mock_data "aws_subnets" {
    defaults = {
      ids = ["subnet-mock1", "subnet-mock2"]
    }
  }
}

run "plan_does_not_error" {
  command = plan
  variables {
    env       = "staging"
    app_image = "ghcr.io/example/app:latest"
  }
}