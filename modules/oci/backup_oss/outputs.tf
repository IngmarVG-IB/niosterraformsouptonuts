output "bucket_name" { value = oci_objectstorage_bucket.backups.name }
output "namespace" { value = data.oci_objectstorage_namespace.this.namespace }
output "s3_compat_endpoint" { value = "https://${data.oci_objectstorage_namespace.this.namespace}.compat.objectstorage.${var.region}.oraclecloud.com" }
output "dynamic_group_name" { value = oci_identity_dynamic_group.nios_backup.name }
