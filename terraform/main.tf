
locals {
  name = var.project_name
}

resource "aws_s3_bucket" "artifacts" {
  count  = var.create_artifacts_bucket && var.artifacts_bucket_name == null ? 1 : 0
  bucket = "${local.name}-${random_id.rand.hex}"
  force_destroy = true
}

resource "random_id" "rand" { byte_length = 4 }

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

# Package Lambda
data "archive_file" "lambda_zip" {
  type        = "zip"
  source_dir  = "${path.module}/../lambda"
  output_path = "${path.module}/lambda.zip"
}

resource "aws_iam_role" "lambda_role" {
  name = "${local.name}-lambda-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect = "Allow",
      Principal = { Service = "lambda.amazonaws.com" },
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "basic" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_policy" "actions" {
  name        = "${local.name}-actions"
  description = "Allow stop/read of EC2/RDS and optional cleanups"
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Sid: "Read",
        Effect: "Allow",
        Action: [
          "ec2:Describe*",
          "rds:Describe*",
          "s3:ListAllMyBuckets",
          "s3:GetBucketTagging"
        ],
        Resource: "*"
      },
      {
        Sid: "StopEC2",
        Effect: "Allow",
        Action: ["ec2:StopInstances"],
        Resource: "*"
      },
      {
        Sid: "StopRDS",
        Effect: "Allow",
        Action: ["rds:StopDBInstance"],
        Resource: "*"
      },
      {
        Sid: "OptionalCleanup",
        Effect: "Allow",
        Action: [
          "ec2:CreateSnapshot",
          "ec2:DeleteVolume",
          "ec2:ReleaseAddress",
          "s3:PutLifecycleConfiguration"
        ],
        Resource: "*"
      },
      {
        Sid: "SNS",
        Effect: "Allow",
        Action: ["sns:Publish"],
        Resource: "*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "attach_actions" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = aws_iam_policy.actions.arn
}

resource "aws_sns_topic" "notifications" {
  name = "${local.name}-sns"
}

resource "aws_lambda_function" "auto_shutdown" {
  function_name = "${local.name}-lambda"
  role          = aws_iam_role.lambda_role.arn
  handler       = "auto_shutdown.lambda_handler"
  runtime       = "python3.11"
  filename      = data.archive_file.lambda_zip.output_path
  timeout       = 900

  environment {
    variables = {
      DRY_RUN      = "true"
      SNS_TOPIC_ARN= aws_sns_topic.notifications.arn
      OPTIONAL_EBS = "false"
      OPTIONAL_EIP = "false"
      REGION       = var.region
      TAG_KEY      = "AutoStop"
      TAG_VALUE    = "true"
    }
  }
}

resource "aws_cloudwatch_log_group" "lambda_lg" {
  name              = "/aws/lambda/${aws_lambda_function.auto_shutdown.function_name}"
  retention_in_days = 14
}

resource "aws_cloudwatch_event_rule" "nightly" {
  name                = "${local.name}-schedule"
  schedule_expression = var.schedule_cron
}

resource "aws_cloudwatch_event_target" "lambda_target" {
  rule      = aws_cloudwatch_event_rule.nightly.name
  target_id = "lambda"
  arn       = aws_lambda_function.auto_shutdown.arn
}

resource "aws_lambda_permission" "allow_events" {
  statement_id  = "AllowExecutionFromEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.auto_shutdown.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.nightly.arn
}

# Grafana EC2
resource "aws_security_group" "grafana_sg" {
  name        = "${local.name}-grafana-sg"
  description = "Allow Grafana from a single CIDR"
  vpc_id      = var.vpc_id

  ingress {
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = [var.grafana_allowed_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_iam_role" "grafana_role" {
  name = "${local.name}-grafana-ec2-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect = "Allow",
      Principal = { Service = "ec2.amazonaws.com" },
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_instance_profile" "grafana_profile" {
  name = "${local.name}-grafana-profile"
  role = aws_iam_role.grafana_role.name
}

resource "aws_iam_role_policy_attachment" "grafana_cw" {
  role       = aws_iam_role.grafana_role.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchReadOnlyAccess"
}

# t3.micro Amazon Linux 2023
data "aws_ami" "al2023" {
  owners      = ["137112412989"]
  most_recent = true
  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }
}

resource "aws_instance" "grafana" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = "t3.micro"
  subnet_id              = var.public_subnet_id
  vpc_security_group_ids = [aws_security_group.grafana_sg.id]
  iam_instance_profile   = aws_iam_instance_profile.grafana_profile.name
  tags = { Name = "${local.name}-grafana" }

  user_data = <<-EOF
              #!/bin/bash
              dnf update -y
              dnf install -y git
              EOF
}

output "grafana_public_ip" { value = aws_instance.grafana.public_ip }
output "grafana_url"       { value = "http://${aws_instance.grafana.public_ip}:3000" }
output "sns_topic_arn"     { value = aws_sns_topic.notifications.arn }
