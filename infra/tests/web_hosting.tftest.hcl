# Checks what the web hosting stack would create. AWS is mocked: the runs below
# "apply" to an in-memory state, with no credentials and nothing created. (They
# can't just plan: the policy document is only read once its ARNs are known.)

mock_provider "aws" {
  mock_resource "aws_s3_bucket" {
    defaults = {
      id                          = "test-bucket"
      arn                         = "arn:aws:s3:::test-bucket"
      bucket_regional_domain_name = "test-bucket.s3.us-east-1.amazonaws.com"
    }
  }

  mock_resource "aws_cloudfront_origin_access_control" {
    defaults = { id = "EOACTEST" }
  }

  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      id          = "EDISTTEST"
      arn         = "arn:aws:cloudfront::123456789012:distribution/EDISTTEST"
      domain_name = "dtest.cloudfront.net"
    }
  }

  # The document is rendered by the provider, so its JSON is a stand-in here.
  # The statements are checked on the data source, and the bucket policy is
  # checked to use this document.
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Id\":\"rendered-policy\"}" }
  }
}

variables {
  bucket_name = "test-bucket"
}

run "bucket_is_private" {
  assert {
    condition     = aws_s3_bucket_public_access_block.web_hosting.bucket == "test-bucket"
    error_message = "The public access block must apply to the hosting bucket."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.web_hosting.block_public_acls,
      aws_s3_bucket_public_access_block.web_hosting.block_public_policy,
      aws_s3_bucket_public_access_block.web_hosting.ignore_public_acls,
      aws_s3_bucket_public_access_block.web_hosting.restrict_public_buckets,
    ])
    error_message = "All four S3 public access blocks must be on."
  }
}

run "bucket_policy_allows_only_this_distribution" {
  assert {
    condition = (
      aws_s3_bucket_policy.allow_cloudfront_oac.bucket == "test-bucket" &&
      aws_s3_bucket_policy.allow_cloudfront_oac.policy == "{\"Id\":\"rendered-policy\"}"
    )
    error_message = "The bucket's policy must be the allow_cloudfront_oac document."
  }

  assert {
    condition = (
      length(data.aws_iam_policy_document.allow_cloudfront_oac.statement) == 1 &&
      data.aws_iam_policy_document.allow_cloudfront_oac.source_policy_documents == null &&
      data.aws_iam_policy_document.allow_cloudfront_oac.override_policy_documents == null
    )
    error_message = "The bucket policy must have exactly one statement."
  }

  assert {
    condition = (
      length(data.aws_iam_policy_document.allow_cloudfront_oac.statement[0].principals) == 1 &&
      alltrue([
        for p in data.aws_iam_policy_document.allow_cloudfront_oac.statement[0].principals :
        p.type == "Service" && toset(p.identifiers) == toset(["cloudfront.amazonaws.com"])
      ])
    )
    error_message = "Only the CloudFront service may be allowed to read the bucket."
  }

  assert {
    condition = (
      toset(data.aws_iam_policy_document.allow_cloudfront_oac.statement[0].actions) == toset(["s3:GetObject"]) &&
      toset(data.aws_iam_policy_document.allow_cloudfront_oac.statement[0].resources) == toset(["arn:aws:s3:::test-bucket/*"])
    )
    error_message = "CloudFront may only read objects in this bucket: no writes, no listing."
  }

  # Without this condition, anyone's CloudFront distribution could read the bucket.
  assert {
    condition = (
      length(data.aws_iam_policy_document.allow_cloudfront_oac.statement[0].condition) == 1 &&
      alltrue([
        for c in data.aws_iam_policy_document.allow_cloudfront_oac.statement[0].condition :
        c.test == "StringEquals" && c.variable == "AWS:SourceArn" &&
        toset(c.values) == toset(["arn:aws:cloudfront::123456789012:distribution/EDISTTEST"])
      ])
    )
    error_message = "The policy must be limited to this distribution's ARN."
  }
}

run "distribution_reads_the_bucket_through_oac" {
  assert {
    condition = (
      length(aws_cloudfront_distribution.s3_distribution.origin) == 1 &&
      alltrue([
        for o in aws_cloudfront_distribution.s3_distribution.origin :
        o.domain_name == "test-bucket.s3.us-east-1.amazonaws.com" &&
        o.origin_access_control_id == "EOACTEST" &&
        o.origin_id == aws_cloudfront_distribution.s3_distribution.default_cache_behavior[0].target_origin_id
      ])
    )
    error_message = "The only origin must be the bucket's private (REST) endpoint, signed through OAC."
  }

  assert {
    condition = (
      aws_cloudfront_origin_access_control.default.origin_access_control_origin_type == "s3" &&
      aws_cloudfront_origin_access_control.default.signing_behavior == "always" &&
      aws_cloudfront_origin_access_control.default.signing_protocol == "sigv4"
    )
    error_message = "OAC must sign every request, or the private bucket answers 403."
  }
}

run "viewers_are_sent_to_https_and_can_only_read" {
  assert {
    condition = (
      aws_cloudfront_distribution.s3_distribution.default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https" &&
      length(aws_cloudfront_distribution.s3_distribution.ordered_cache_behavior) == 0
    )
    error_message = "HTTP must redirect to HTTPS, with no other cache behavior that could skip it."
  }

  assert {
    condition     = toset(aws_cloudfront_distribution.s3_distribution.default_cache_behavior[0].allowed_methods) == toset(["GET", "HEAD"])
    error_message = "The static site only needs GET and HEAD."
  }
}

run "responses_are_compressed" {
  assert {
    condition     = aws_cloudfront_distribution.s3_distribution.default_cache_behavior[0].compress
    error_message = "Set compress = true: uncompressed, the app is three times the download."
  }
}

run "app_routes_are_served_by_index_html" {
  assert {
    condition = (
      aws_cloudfront_distribution.s3_distribution.enabled &&
      aws_cloudfront_distribution.s3_distribution.default_root_object == "index.html"
    )
    error_message = "/ must serve index.html."
  }

  # S3 answers 403, not 404, for a missing object the caller may not list. The
  # policy above grants no s3:ListBucket, so the 403 rule does the routing.
  assert {
    condition = alltrue([
      for code in [403, 404] : anytrue([
        for r in aws_cloudfront_distribution.s3_distribution.custom_error_response :
        r.error_code == code && r.response_code == 200 && r.response_page_path == "/index.html"
      ])
    ])
    error_message = "403 and 404 from S3 must serve /index.html with a 200, or deep links break."
  }
}

run "outputs_name_what_a_deploy_needs" {
  assert {
    condition     = output.s3_bucket_name == "test-bucket"
    error_message = "s3_bucket_name must be the bucket to upload the web build to."
  }

  assert {
    condition     = output.cloudfront_domain_name == "dtest.cloudfront.net"
    error_message = "cloudfront_domain_name must be the site's address."
  }

  assert {
    condition     = output.cloudfront_distribution_id == "EDISTTEST"
    error_message = "cloudfront_distribution_id must be the distribution to invalidate."
  }
}
