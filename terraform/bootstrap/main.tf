terraform {
  required_version = ">= 1.7"
  # NO backend block — uses local state
}

provider "aws" { region = "us-east-1" }

resource "aws_s3_bucket" "tfstate" {
  bucket = "your-unique-tfstate-bucket-name"  # must be globally unique
}

resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

# Option A: S3 native locking (Terraform >= 1.10, no DynamoDB needed)
# Just use use_lockfile = true in backend.tf — no resource needed here.

# Option B: DynamoDB locking (if you keep dynamodb_table in backend.tf)
resource "aws_dynamodb_table" "tflock" {
  name         = "devops-task-tflock"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"
  attribute {
    name = "LockID"
    type = "S"
  }
}