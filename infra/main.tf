terraform {
  # I am adding required_version to make sure this code runs with a known Terraform version
  # and avoids unexpected behavior in older versions.
  required_version = ">= 1.5.0"

  required_providers {
    # I am adding the AWS provider because we are creating AWS resources (VPC, Lambda, IAM, etc.).
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }

    # I am adding the archive provider because I want Terraform to zip my Lambda code automatically.
    archive = {
      source  = "hashicorp/archive"
      version = ">= 2.4"
    }
  }
}

provider "aws" {
  # I am setting the region from a variable so this stack can be deployed in any region easily.
  region = var.aws_region
}

# -----------------------
# Networking: VPC + Public/Private Subnets + NAT
# -----------------------

resource "aws_vpc" "this" {
  # I am creating a dedicated VPC to isolate networking for this Lambda and follow best practice.
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.project_name}-vpc" }
}

resource "aws_internet_gateway" "igw" {
  # I am adding an Internet Gateway because the public subnet needs internet access,
  # and the NAT Gateway will use it for outbound traffic.
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.project_name}-igw" }
}

resource "aws_subnet" "public" {
  # I am adding a public subnet because NAT Gateway must be placed in a public subnet.
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.public_subnet_cidr
  availability_zone       = var.az
  map_public_ip_on_launch = true

  tags = { Name = "${var.project_name}-public" }
}

resource "aws_subnet" "private" {
  # I am adding a private subnet because the requirement says Lambda must run within a VPC,
  # and typically we run Lambda in a private subnet for security.
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.private_subnet_cidr
  availability_zone       = var.az
  map_public_ip_on_launch = false

  tags = { Name = "${var.project_name}-private" }
}

# Public route table -> IGW
resource "aws_route_table" "public" {
  # I am creating a public route table so the public subnet routes internet traffic via IGW.
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.project_name}-public-rt" }
}

resource "aws_route" "public_internet" {
  # I am adding this default route because public subnet resources must reach the internet.
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.igw.id
}

resource "aws_route_table_association" "public_assoc" {
  # I am associating the public subnet with the public route table.
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# NAT Gateway (in public subnet)
resource "aws_eip" "nat" {
  # I am allocating an Elastic IP because NAT Gateway requires an EIP for outbound internet traffic.
  domain = "vpc"
  tags   = { Name = "${var.project_name}-nat-eip" }
}

resource "aws_nat_gateway" "nat" {
  # I am adding NAT Gateway because Lambda in a private subnet still needs outbound access
  # to call AWS public APIs (EC2 Describe/Delete Snapshot) and to send logs to CloudWatch.
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id
  depends_on    = [aws_internet_gateway.igw]
  tags          = { Name = "${var.project_name}-nat" }
}

# Private route table -> NAT
resource "aws_route_table" "private" {
  # I am creating a private route table so the private subnet can route outbound traffic via NAT.
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.project_name}-private-rt" }
}

resource "aws_route" "private_nat" {
  # I am adding this default route so private subnet can reach AWS services through NAT Gateway.
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.nat.id
}

resource "aws_route_table_association" "private_assoc" {
  # I am associating the private subnet with the private route table.
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# -----------------------
# Security Group for Lambda (egress only)
# -----------------------
resource "aws_security_group" "lambda_sg" {
  # I am creating a security group for the Lambda to control network traffic.
  # We only allow outbound because Lambda does not need inbound connections.
  name        = "${var.project_name}-lambda-sg"
  description = "Lambda SG egress only"
  vpc_id      = aws_vpc.this.id

  egress {
    # I am allowing all outbound traffic so the Lambda can reach AWS APIs and CloudWatch endpoints.
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.project_name}-lambda-sg" }
}

# -----------------------
# IAM Role for Lambda
# -----------------------
resource "aws_iam_role" "lambda_role" {
  # I am creating an IAM role because Lambda needs permissions to:
  # - write logs to CloudWatch
  # - manage ENIs in the VPC
  # - describe/delete snapshots
  name = "${var.project_name}-lambda-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect = "Allow",
      Principal = { Service = "lambda.amazonaws.com" },
      Action = "sts:AssumeRole"
    }]
  })
}

# Attach AWS managed policies for logs + VPC ENI
resource "aws_iam_role_policy_attachment" "basic_exec" {
  # I am attaching this managed policy because it gives standard CloudWatch logs permissions.
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "vpc_access" {
  # I am attaching this managed policy because Lambda in a VPC needs ENI permissions.
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

# Custom least-needed policy for snapshots
resource "aws_iam_policy" "snapshot_policy" {
  # I am creating a custom policy because this Lambda must list and delete snapshots.
  name = "${var.project_name}-snapshot-policy"

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect = "Allow",
      Action = [
        "ec2:DescribeSnapshots",
        "ec2:DeleteSnapshot"
      ],
      Resource = "*"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "snapshot_attach" {
  # I am attaching the snapshot policy so Lambda can perform snapshot cleanup.
  role       = aws_iam_role.lambda_role.name
  policy_arn = aws_iam_policy.snapshot_policy.arn
}

# -----------------------
# Package Lambda as ZIP using Terraform
# -----------------------
data "archive_file" "lambda_zip" {
  # I am using archive_file so Terraform automatically zips the Lambda code folder during deployment.
  type        = "zip"
  source_dir  = "${path.module}/../lambda"
  output_path = "${path.module}/build/lambda.zip"
}

# -----------------------
# Lambda Function (runs in private subnet)
# -----------------------
resource "aws_lambda_function" "snapshot_delete" {
  # I am creating the Lambda function that will delete snapshots older than retention days.
  function_name = "${var.project_name}-fn"
  role          = aws_iam_role.lambda_role.arn

  runtime = "python3.11"
  handler = "handler.lambda_handler"

  filename         = data.archive_file.lambda_zip.output_path
  source_code_hash = data.archive_file.lambda_zip.output_base64sha256

  timeout     = 60
  memory_size = 128

  vpc_config {
    # I am placing Lambda in the private subnet to meet the requirement "Lambda runs within a specified VPC".
    subnet_ids         = [aws_subnet.private.id]
    security_group_ids = [aws_security_group.lambda_sg.id]
  }

  environment {
    # I am passing settings as env vars so behavior can be changed without code changes.
    variables = {
      RETENTION_DAYS = tostring(var.retention_days)
      DRY_RUN        = tostring(var.dry_run)
      SKIP_TAG_KEY   = var.skip_tag_key
      REGION         = var.aws_region
    }
  }
}

# -----------------------
# EventBridge scheduled trigger (daily) - optional
# -----------------------
resource "aws_cloudwatch_event_rule" "daily" {
  # I am adding this schedule rule to trigger the Lambda automatically every day (bonus requirement).
  count               = var.enable_schedule ? 1 : 0
  name                = "${var.project_name}-daily"
  schedule_expression = var.schedule_expression
}

resource "aws_cloudwatch_event_target" "target" {
  # I am connecting the EventBridge rule to the Lambda so it gets invoked on schedule.
  count = var.enable_schedule ? 1 : 0
  rule  = aws_cloudwatch_event_rule.daily[0].name
  arn   = aws_lambda_function.snapshot_delete.arn
}

resource "aws_lambda_permission" "allow_eventbridge" {
  # I am granting EventBridge permission to invoke the Lambda.
  count         = var.enable_schedule ? 1 : 0
  statement_id  = "AllowEventBridgeInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.snapshot_delete.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.daily[0].arn
}
