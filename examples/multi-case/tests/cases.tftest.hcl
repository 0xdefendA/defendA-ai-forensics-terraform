# Plans the example against a mocked AWS provider. Run with: terraform test

mock_provider "aws" {
  mock_data "aws_subnets" {
    defaults = {
      ids = ["subnet-0123456789abcdef0"]
    }
  }

  mock_data "aws_subnet" {
    defaults = {
      vpc_id            = "vpc-0123456789abcdef0"
      availability_zone = "us-east-1b"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_resource "aws_instance" {
    defaults = {
      id                = "i-0123456789abcdef0"
      availability_zone = "us-east-1a"
    }
  }

  mock_resource "aws_ebs_volume" {
    defaults = {
      id = "vol-0123456789abcdef0"
    }
  }
}

override_resource {
  target          = module.evidence_bucket[0].aws_s3_bucket.evidence
  override_during = plan
  values = {
    id = "example-org-dfai-evidence"
  }
}

variables {
  region          = "us-east-1"
  ami_id          = "ami-02dea67ffa6c57e4f"
  evidence_bucket = "example-org-dfai-evidence"
}

run "opens_one_case_per_entry" {
  command = plan

  variables {
    cases = {
      "acme-bec"    = { device_name = "/dev/sdf", volume_size_gb = 200 }
      "laptop-0042" = { device_name = "/dev/sdg", volume_size_gb = 500, intake_mode = "mount" }
    }
  }

  assert {
    condition     = toset(keys(module.case)) == toset(["acme-bec", "laptop-0042"])
    error_message = "Expected one case module per entry in var.cases."
  }

  assert {
    condition     = module.case["laptop-0042"].evidence_uri == "s3://example-org-dfai-evidence/laptop-0042/evidence/"
    error_message = "Evidence prefix should default to <case>/evidence/."
  }
}

run "case_volumes_follow_the_subnet_zone" {
  command = plan

  variables {
    cases = {
      "acme-bec" = { device_name = "/dev/sdf", volume_size_gb = 200 }
    }
  }

  # The mocked instance is in us-east-1a. Case volumes must take the
  # subnet's zone, which is known at plan time, so replacing the instance
  # does not replace them.
  assert {
    condition     = module.workstation.workstation.availability_zone == "us-east-1b"
    error_message = "Case volumes should take their zone from the subnet, not the instance."
  }
}

run "rejects_shared_device_names" {
  command = plan

  variables {
    cases = {
      "acme-bec"    = { device_name = "/dev/sdf", volume_size_gb = 200 }
      "laptop-0042" = { device_name = "/dev/sdf", volume_size_gb = 500 }
    }
  }

  expect_failures = [var.cases]
}

run "rejects_invalid_case_names" {
  command = plan

  variables {
    cases = {
      "acme bec" = { device_name = "/dev/sdf", volume_size_gb = 200 }
    }
  }

  expect_failures = [var.cases]
}

run "no_cases_is_valid" {
  command = plan

  variables {
    cases = {}
  }

  assert {
    condition     = length(module.case) == 0
    error_message = "Expected no case modules."
  }
}
