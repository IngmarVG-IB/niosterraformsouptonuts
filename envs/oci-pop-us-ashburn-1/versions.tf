terraform {
  required_version = ">= 1.6.0"

  required_providers {
    oci = {
      source  = "oracle/oci"
      version = ">= 10.0.0, < 11.0.0"
    }
  }

  # Uncomment and configure after provisioning the OSS bucket for state:
  # backend "s3" {
  #   bucket                      = "tf-state-nios"
  #   key                         = "oci-pop-us-ashburn-1/terraform.tfstate"
  #   region                      = "us-ashburn-1"
  #   endpoint                    = "https://<namespace>.compat.objectstorage.us-ashburn-1.oraclecloud.com"
  #   shared_credentials_file     = "~/.oci/oci_s3_credentials"
  #   skip_credentials_validation = true
  #   skip_metadata_api_check     = true
  #   skip_region_validation      = true
  #   force_path_style            = true
  # }
}
