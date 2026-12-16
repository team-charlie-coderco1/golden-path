# TEMPORARY test file. Do not merge.
# The resource tag overrides the default CostCentre with an empty value.
resource "aws_cloudwatch_log_group" "tag_test" {
  name = "/golden-path/tag-test"
  tags = {
    CostCentre = ""
  }
}
