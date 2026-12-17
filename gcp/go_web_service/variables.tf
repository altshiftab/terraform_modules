variable "name" {
  type        = string
  description = "The name of the service. Also the stem of the service account this module creates, which is what bounds its length."

  validation {
    # What Cloud Run will accept as a service name.
    condition     = can(regex("^[a-z]([-a-z0-9]*[a-z0-9])?$", var.name)) && length(var.name) <= 63
    error_message = "name must be a lowercase Cloud Run service name -- letters, digits and inner hyphens, starting with a letter -- of at most 63 characters."
  }

  validation {
    # The service account is "<name>-sa" and GCP caps an account id at 30
    # characters, so the name has 27. Checked here because the failure is
    # otherwise an error about an account id the caller never wrote, raised
    # after everything else in the plan has already been worked out.
    condition     = var.existing_service_account_email != "" || (length(var.name) >= 3 && length(var.name) <= 27)
    error_message = "name must be 3-27 characters when this module creates the service account, since the account id is \"<name>-sa\" and GCP caps that at 30. Pass existing_service_account_email to use a longer name."
  }
}

variable "project_id" {
  type        = string
  description = "GCP project identifier"
}

variable "region" {
  type        = string
  description = "The GCP region."
}

variable "image_url" {
  type        = string
  description = "The URL of the image."
}

variable "domain_names" {
  type        = list(string)
  description = "The domains names of the service."
}

variable "environment_variables" {
  type        = map(string)
  description = "Environment variables."
  default     = {}
}

variable "secret_environment_variables" {
  type        = map(string)
  description = "Secret environment variables."
  default     = {}
}

variable "public" {
  type        = bool
  description = "Whether the service is publicly accessible. If false, IAP is enabled."
  default     = false
}

# The backend service and its network endpoint group exist to be pointed at: by
# a load balancer's url map, or by IAP, which is configured on the backend
# service itself. A service fronted by Firebase Hosting is reached over its
# run.app address instead, and needs neither -- they then sit there attached to
# nothing, which is not free of cost so much as free of purpose.
variable "create_backend_service" {
  type        = bool
  description = "Whether to create the backend service and the network endpoint group behind it. Needed by a load balancer that routes to this service, and by IAP; not by a service fronted by Firebase Hosting."
  default     = true

  validation {
    condition     = var.create_backend_service || var.public
    error_message = "create_backend_service cannot be false while public is false: IAP is configured on the backend service, so a service gated by it has to have one."
  }
}

variable "members" {
  type        = list(string)
  description = "The members with access to the service. Only used when public is false."
  default     = []
}

variable "iap_oauth_client_id" {
  type    = string
  default = ""
}

variable "iap_oauth_client_secret" {
  type    = string
  default = ""
}

variable "ingress" {
  type        = string
  description = "Who may reach the service directly."
  default     = "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER"

  # The default blocks external requests to the `.run.app` address, so the load
  # balancer is the only way in and everything it does on the way past -- header
  # stripping, Cloud Armor, IAP -- cannot be walked around.
  #
  # Firebase Hosting cannot use that: it reaches the service over the public
  # run.app URL, so fronting a service with gcp/firebase_hosting means
  # "INGRESS_TRAFFIC_ALL" and accepting that the address answers to anyone the
  # service itself does not turn away.
  validation {
    condition = contains(
      ["INGRESS_TRAFFIC_ALL", "INGRESS_TRAFFIC_INTERNAL_ONLY", "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER"],
      var.ingress,
    )
    error_message = "ingress must be one of INGRESS_TRAFFIC_ALL, INGRESS_TRAFFIC_INTERNAL_ONLY or INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER."
  }
}

variable "use_http2" {
  type    = bool
  default = true
}

variable "execution_environment" {
  type    = string
  default = null
}

variable "existing_service_account_email" {
  type    = string
  default = ""
}

variable "network_interfaces" {
  type = list(object({
    network    = string
    subnetwork = string
  }))
  default = []
}

variable "cloud_sql_connections" {
  type        = list(string)
  description = "List of Cloud SQL instance connection names to connect to."
  default     = []
}

variable "firewall_config" {
  type = object(
    {
      project_id             = string
      network_id             = string
      subnetwork_range       = string
      firewall_policy        = string
      fqdns                  = list(string)
      priority               = number
      name                   = optional(string)
      subnetwork_iam_members = optional(list(string), [])
    }
  )
  default = null
}

variable "security_policy_id" {
  type        = string
  description = "Optional Cloud Armor security policy (self_link / id) to attach to the backend service. Leave null to skip."
  default     = null
}
variable "request_timeout_seconds" {
  type        = number
  description = "How long the service may take over a request before it is cut off. Applied to the service itself: a load balancer fronting a serverless NEG cannot be given a timeout, and refuses one rather than ignoring it. Null leaves the service's own default, which is this same 300 seconds."
  default     = 300

  validation {
    # Cloud Run's ceiling. Asked for more, the API refuses the whole service.
    condition     = var.request_timeout_seconds == null || (var.request_timeout_seconds > 0 && var.request_timeout_seconds <= 3600)
    error_message = "request_timeout_seconds must be between 1 and 3600, the longest a Cloud Run request may take."
  }
}

variable "max_instance_request_concurrency" {
  type        = number
  description = "How many requests an instance serves at once. The service runs one instance at most, so this is the whole service's ceiling: a request past it waits for one to end, and is refused with 429 if none does in time. Cloud Run's ceiling, 1000, as a Go service handles many at once; lower where each request may hold much memory and nothing else bounds it."
  default     = 1000

  validation {
    condition     = var.max_instance_request_concurrency >= 1 && var.max_instance_request_concurrency <= 1000 && floor(var.max_instance_request_concurrency) == var.max_instance_request_concurrency
    error_message = "max_instance_request_concurrency must be a whole number between 1 and 1000, Cloud Run's limits."
  }
}

variable "binary_authorization" {
  type        = bool
  description = "Whether the service is enrolled in the project's Binary Authorization policy. What enrolment means is the policy's to decide: under a dry-run policy every deploy is admitted and the ones that would have been refused are logged, and under an enforced one they are refused."
  default     = true
}

variable "memory_mib" {
  type        = number
  description = "The container's memory limit, in MiB. The Go runtime is told nine tenths of it, as GOMEMLIMIT, unless environment_variables sets its own. Cloud Run's default, 512, unless a service needs more."
  default     = 512

  validation {
    # Cloud Run's floor, and a whole number of MiB, which both units are written in.
    condition     = var.memory_mib >= 128 && floor(var.memory_mib) == var.memory_mib
    error_message = "memory_mib must be a whole number of MiB, at least 128, Cloud Run's minimum."
  }
}

variable "cpu" {
  type        = string
  description = "The container's CPU limit, in Cloud Run's notation. Declared beside the memory, as the limits are one map. \"1000m\" -- one CPU, as the API writes it back -- is Cloud Run's default."
  default     = "1000m"
}
