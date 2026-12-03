resource "newrelic_alert_policy" "non_urgent" {
  account_id = var.newrelic_account_id
  name       = "${var.newrelic_app_name} Non Urgent"
}

resource "newrelic_alert_policy" "urgent" {
  account_id = var.newrelic_account_id
  name       = "${var.newrelic_app_name} Urgent"
}

# health check monitor

resource "newrelic_synthetics_monitor" "health_check" {
  count = var.service_healthcheck_url != null ? 1 : 0

  name                = "${var.newrelic_app_name} Health check"
  bypass_head_request = var.bypass_head_request
  type                = "SIMPLE"
  uri                 = var.service_healthcheck_url
  period              = "EVERY_MINUTE"
  status              = "ENABLED"
  locations_public    = ["US_EAST_1", "US_WEST_1", "EU_WEST_1", "EU_WEST_3", "AP_NORTHEAST_1", "AP_SOUTHEAST_2"]
}

resource "newrelic_nrql_alert_condition" "health_check" {
  count = var.service_healthcheck_url != null ? 1 : 0

  account_id = var.newrelic_account_id
  policy_id  = newrelic_alert_policy.urgent.id

  name        = "${var.newrelic_app_name}: health check"
  runbook_url = var.runbook_url
  enabled     = true

  aggregation_window = 300
  aggregation_method = "event_flow"
  aggregation_delay  = 180
  slide_by           = 30

  fill_option = var.alert_health_check_fill_option
  fill_value  = var.alert_health_check_fill_value

  lifecycle {
    precondition {
      condition     = var.alert_health_check_fill_option != "static" || var.alert_health_check_fill_value != null
      error_message = "alert_health_check_fill_value must be set when alert_health_check_fill_option is 'static'"
    }
  }

  violation_time_limit_seconds = 86400

  critical {
    operator              = "above"
    threshold             = var.alert_health_check_threshold
    threshold_duration    = var.alert_health_check_duration
    threshold_occurrences = "ALL"
  }

  nrql {
    query = <<-EOF
        SELECT filter(count(*), WHERE result = 'FAILED')
        FROM SyntheticCheck
        WHERE monitorName = '${newrelic_synthetics_monitor.health_check[0].name}'
        EOF
  }
}

resource "newrelic_nrql_alert_condition" "error_rate" {
  count = var.alert_error_rate_enable ? 1 : 0

  account_id = var.newrelic_account_id
  policy_id  = newrelic_alert_policy.urgent.id

  name        = "${var.newrelic_app_name}: too many sustained errors"
  runbook_url = var.runbook_url
  enabled     = true

  aggregation_method = "event_flow"
  aggregation_delay  = 180
  slide_by           = 30

  fill_option = var.alert_error_rate_fill_option
  fill_value  = var.alert_error_rate_fill_value

  type               = var.alert_error_rate_type
  baseline_direction = var.alert_error_rate_type == "baseline" ? var.alert_error_rate_baseline_direction : null

  lifecycle {
    precondition {
      condition     = var.alert_error_rate_fill_option != "static" || var.alert_error_rate_fill_value != null
      error_message = "alert_error_rate_fill_value must be set when alert_error_rate_fill_option is 'static'"
    }
    precondition {
      condition     = contains(["static", "baseline"], var.alert_error_rate_type)
      error_message = "alert_error_rate_type must be 'static' or 'baseline'"
    }
    precondition {
      condition     = var.alert_error_rate_type != "baseline" || var.alert_error_rate_baseline_direction != null
      error_message = "alert_error_rate_baseline_direction must be set when alert_error_rate_type is 'baseline'"
    }
  }

  violation_time_limit_seconds = 86400

  critical {
    operator              = "above"
    threshold             = var.alert_error_rate_threshold
    threshold_duration    = var.alert_error_rate_duration
    threshold_occurrences = "ALL"
  }

  # The operation 'percentage(count(*), WHERE error IS TRUE)' can be represented as follows:
  #
  # Transaction events with error
  # –––––––––––––––––––––––––––––
  # Transaction events (overall)
  #
  # For intervals with no events the operation ends up being 0 / 0, which returns NULL.
  # To avoid this problem we use a query that ensures the denominator is always a non-zero value.
  nrql {
    query = <<-EOF
        SELECT 100 * (
          filter(count(*), WHERE error IS TRUE) / (count(*) + 1e-10)
        ) as Percentage
        FROM Transaction
        WHERE appName = '${var.newrelic_fully_qualified_app_name}'
        EOF
  }
}

resource "newrelic_nrql_alert_condition" "high_latency_urgent" {
  account_id = var.newrelic_account_id
  policy_id  = newrelic_alert_policy.urgent.id

  name        = "${var.newrelic_app_name}: high latency for 50% of requests"
  runbook_url = var.runbook_url
  enabled     = true

  aggregation_method = "event_flow"
  aggregation_delay  = 180
  slide_by           = 30

  fill_option = var.alert_high_latency_urgent_fill_option
  fill_value  = var.alert_high_latency_urgent_fill_value

  lifecycle {
    precondition {
      condition     = var.alert_high_latency_urgent_fill_option != "static" || var.alert_high_latency_urgent_fill_value != null
      error_message = "alert_high_latency_urgent_fill_value must be set when alert_high_latency_urgent_fill_option is 'static'"
    }
  }

  violation_time_limit_seconds = 86400

  critical {
    operator              = "above"
    threshold             = var.alert_high_latency_urgent_threshold
    threshold_duration    = var.alert_high_latency_urgent_duration
    threshold_occurrences = "ALL"
  }

  nrql {
    query = <<-EOF
        SELECT percentile(duration * 1000, 50)
        FROM Transaction
        WHERE appName = '${var.newrelic_fully_qualified_app_name}'${local.latency_filter_clause}
        EOF
  }
}

resource "newrelic_nrql_alert_condition" "status_code_error_rate" {
  for_each = { for i, val in var.status_code_alerts : i => val }

  account_id = var.newrelic_account_id
  policy_id  = each.value.urgent ? newrelic_alert_policy.urgent.id : newrelic_alert_policy.non_urgent.id

  name        = each.value.name
  runbook_url = var.runbook_url
  enabled     = true

  aggregation_method = "event_flow"
  aggregation_delay  = 180
  slide_by           = 30

  fill_option = each.value.fill_option
  fill_value  = each.value.fill_value

  type               = each.value.type
  baseline_direction = each.value.type == "baseline" ? each.value.baseline_direction : null

  lifecycle {
    precondition {
      condition     = each.value.fill_option != "static" || each.value.fill_value != null
      error_message = "fill_value must be set when fill_option is 'static' for alert: ${each.value.name}"
    }
    precondition {
      condition     = contains(["static", "baseline"], each.value.type)
      error_message = "type must be 'static' or 'baseline' for alert: ${each.value.name}"
    }
    precondition {
      condition     = each.value.type != "baseline" || each.value.baseline_direction != null
      error_message = "baseline_direction must be set when type is 'baseline' for alert: ${each.value.name}"
    }
  }

  violation_time_limit_seconds = 86400

  critical {
    operator              = "above"
    threshold             = each.value.threshold
    threshold_duration    = each.value.duration
    threshold_occurrences = "ALL"
  }

  # The operation 'percentage(count(*), WHERE response.status LIKE 'status_code_pattern')' can be represented as follows:
  #
  # Transaction events with status code
  # ––––––––––––––––––––––––––––––––––––––
  #     Transaction events (overall)
  #
  # For intervals with no events the operation ends up being 0 / 0, which returns NULL.
  # To avoid this problem we use a query that ensures the denominator is always a non-zero value.
  nrql {
    query = <<-EOF
        SELECT 100 * (
          filter(count(*), WHERE ${var.response_status_variable_name} LIKE '${each.value.status_code_pattern}') / (count(*) + 1e-10)
        ) as Percentage
        FROM Transaction
        WHERE appName = '${var.newrelic_fully_qualified_app_name}'
        ${each.value.extra_nrql_conditions != null ? "AND ${each.value.extra_nrql_conditions}" : ""}
        EOF
  }
}

resource "newrelic_nrql_alert_condition" "high_latency_non_urgent" {
  account_id = var.newrelic_account_id
  policy_id  = newrelic_alert_policy.non_urgent.id

  name        = "${var.newrelic_app_name}: high latency for 1% of requests"
  runbook_url = var.runbook_url
  enabled     = true

  aggregation_method = "event_flow"
  aggregation_delay  = 180
  slide_by           = 30

  fill_option = var.alert_high_latency_non_urgent_fill_option
  fill_value  = var.alert_high_latency_non_urgent_fill_value

  lifecycle {
    precondition {
      condition     = var.alert_high_latency_non_urgent_fill_option != "static" || var.alert_high_latency_non_urgent_fill_value != null
      error_message = "alert_high_latency_non_urgent_fill_value must be set when alert_high_latency_non_urgent_fill_option is 'static'"
    }
  }

  violation_time_limit_seconds = 86400

  critical {
    operator              = "above"
    threshold             = var.alert_high_latency_non_urgent_threshold
    threshold_duration    = var.alert_high_latency_non_urgent_duration
    threshold_occurrences = "ALL"
  }

  nrql {
    query = <<-EOF
        SELECT percentile(duration * 1000, 99)
        FROM Transaction
        WHERE appName = '${var.newrelic_fully_qualified_app_name}'${local.latency_filter_clause}
        EOF
  }
}
