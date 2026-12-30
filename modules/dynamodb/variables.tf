variable "table_name" {
  type        = string
  description = "DynamoDB table name"
}

variable "hash_key" {
  type        = string
  description = "Partition key attribute name"
}

variable "hash_key_type" {
  type        = string
  description = "Partition key type: S (String), N (Number), B (Binary)"
  default     = "S"
}

variable "range_key" {
  type        = string
  description = "Sort key attribute name (optional)"
  default     = null
}

variable "range_key_type" {
  type        = string
  description = "Sort key type: S (String), N (Number), B (Binary)"
  default     = "S"
}

variable "enable_point_in_time_recovery" {
  type        = bool
  description = "Enable Point-In-Time Recovery (recommended for prod)"
  default     = false
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "deletion_protection_enabled" {
  type        = bool
  description = "Impide borrar la tabla (también desde Terraform) hasta desactivarlo. Recomendado para tablas fuente de verdad"
  default     = false
}

variable "stream_view_type" {
  type        = string
  description = "Si se indica, activa DynamoDB Streams con esa vista (KEYS_ONLY, NEW_IMAGE, OLD_IMAGE o NEW_AND_OLD_IMAGES)"
  default     = null

  validation {
    condition     = var.stream_view_type == null || contains(["KEYS_ONLY", "NEW_IMAGE", "OLD_IMAGE", "NEW_AND_OLD_IMAGES"], coalesce(var.stream_view_type, "x"))
    error_message = "stream_view_type debe ser KEYS_ONLY, NEW_IMAGE, OLD_IMAGE o NEW_AND_OLD_IMAGES."
  }
}
