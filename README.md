# Demo customizing Azure Landing Zone Accelerator

This repository contains a demonstration of using the Azure Landing Zones (ALZ) Accelerator to streamline the deployment and management of Azure resources.

## Prerequisites

1. At least 3 active Azure subscriptions put in the Azure Root Management Group.
2. Azure CLI installed and configured: You must be logged in to your Azure account and have the necessary permissions to manage resources.
3. PowerShell 7 or later installed.
4. Terraform cli installed.
5. Network access to the ALZ Accelerator github repository.

## Deployment Steps

### Update the `demo_alz\config\inputs.yaml` file with your Azure subscription IDs and other necessary configuration values.

The config file `demo_alz\config\inputs.yaml` contains the necessary Azure subscription IDs and other configuration values required for deploying the ALZ Accelerator:

1. On line 11, Update the `bootstrap_location` with the desired azure region location for the bootstrap resources.
   ```yaml
   bootstrap_location: "<desired-bootstrap-location>"
   ```
   
   The `bootstrap_location` should be set to a valid Azure region **Programmatic name**, such as `eastus` or `westeurope` , see [Azure regions list](https://learn.microsoft.com/azure/reliability/regions-list) for all available regions.
2. From line 17, Update the `management`, `identity`, `connectivity`, and `security` subscription IDs with your actual Azure subscription IDs:
   ```yaml
   subscription_ids:
     management: "<management-subscription-id>"
     identity: "<identity-subscription-id>"
     connectivity: "<connectivity-subscription-id>"
     security: "<security-subscription-id>"
   ```
   
   You can leave certain subscription IDs empty if you do not want to create a matched management group and associated Azure resources for that subscription.

3. Update config value from line 34~47, Terraform state storage configuration in the `demo_alz/config/inputs.yaml` file. This includes specifying the residing Azure resource group, storage account, container, managed identity for storing the Terraform state:<br/>(Those variables are defined in this [terraform source code in github repository](https://github.com/Azure/accelerator-bootstrap-modules/blob/main/alz/local/variables.tf))
   
   ```yaml
   resource_names:
     resource_group_state: "rg-mgmt-terraform"
     resource_group_identity: "rg-mgmt-terraform"
     storage_account: "" # storage account assigned for bootstrap resources, must obey the Azure naming rules of storage account names
     storage_container: "" # container assigned for bootstrap resources
   ```
   
   The line 46 `storage_account_replicatwion_type` is recommended to set to "ZRS", but currently Taiwan North region only supports "LRS".

   ```yaml
   ## Whether to create bootstrap resource in Azure
   # This is not required if you plan to setup you own Identities, etc.
   create_bootstrap_resources_in_azure: true
   storage_account_replicatwion_type: "LRS"  # Currently Taiwan North region only supports LRS for storage account replication
   move_subscriptions_to_target_management_group: true
   ```

### Update the `demo_alz\config\platform-landing-zone.tfvars` file with your desired configuration for the platform landing zone.

1. Update line 36 of the `demo_alz\config\platform-landing-zone.tfvars` file to correctly specify the e-mail address for security contact.
   
   ```hcl
   names = {
     # Defender email security contact
     defender_email_security_contact = "the-security-contact@example.com" # replace with the actual security contact email

     # ...other configuration #
   }
   ```

2. Update line 42~51 to specify the service you want to create in the platform landing zone.
   
   ```hcl
    # Resource provisioning primary connectivity
    primary_firewall_enabled                                             = true
    primary_firewall_sku_tier                                            = "Standard"
    primary_firewall_management_ip_enabled                               = true
    primary_virtual_network_gateway_express_route_enabled                = false
    primary_virtual_network_gateway_express_route_hobo_public_ip_enabled = false
    primary_virtual_network_gateway_vpn_enabled                          = false
    primary_private_dns_zones_enabled                                    = true
    primary_private_dns_auto_registration_zone_enabled                   = false
    primary_private_dns_resolver_enabled                                 = true
    primary_bastion_enabled                                              = true
    ```

3. Update line 54~59 if you want to customize the naming of Azure resource groups in the platform landing zone.

   ```hcl
   # Resource group names
   management_resource_group_name               = "rg-mgmt"
   connectivity_hub_primary_resource_group_name = "rg-central-dmz"
   dns_resource_group_name                      = "rg-central-dns-$${starter_location_01}"
   ddos_resource_group_name                     = "rg-hub-ddos-$${starter_location_01}"
   asc_export_resource_group_name               = "rg-asc-export-$${starter_location_01}"
   service_health_alerts_resource_group_name    = "rg-service-health-alerts-$${starter_location_01}"
   ```

4. Update line 91~97 if you want to customize the IP/Network configuration in the platform landing zone.

   ```hcl
   names = {
     # ... other configurations #
    
     # IP Ranges Primary
     # Regional Address Space: 10.0.0.0/16
     primary_hub_address_space                          = "10.0.0.0/16"
     primary_hub_virtual_network_address_space          = "10.0.0.0/22"
     primary_firewall_subnet_address_prefix             = "10.0.0.0/26"
     primary_firewall_management_subnet_address_prefix  = "10.0.0.192/26"
     primary_bastion_subnet_address_prefix              = "10.0.0.64/26"
     primary_gateway_subnet_address_prefix              = "10.0.0.128/27"
     primary_private_dns_resolver_subnet_address_prefix = "10.0.0.160/28"
   } 
   ```

### Run commands in PowerShell to generate the Terraform configuration files and initialize the Terraform state storage environment

#### Set up PowerShell environment for Terraform generation

Fist, we need to set correct console encoding so the log file can properly capture all output.

```powershell
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8;$PSStyle.OutputRendering = 'Ansi';
```

Set PowerShell variables:

```powershell
$targetFolderPath = "./demo_alz";$genTfOutput = "pwsh_gen_tf";
```

#### Run Powershell script to copy patched Terraform configuration files

On project root folder, run the following PowerShell command to copy the patched Terraform configuration files:

```powershell
.\patch_files.ps1 -DestinationRoot "$targetFolderPath/$genTfOutput"
```

#### Run `Depploy-Accelerator` to generate the Terraform configuration files

1. On project root folder, run the following PowerShell command to generate the Terraform configuration files:

    ```powershell
    Deploy-Accelerator -terraform_version latest -http_request_max_retry_count 3 -inputs "$targetFolderPath/config/inputs.yaml", "$targetFolderPath/config/platform-landing-zone.tfvars" -starterAdditionalFiles "$targetFolderPath/config/lib" -output "$targetFolderPath/$genTfOutput" -auto_approve *>&1 | Tee-Object -FilePath run_deploy_accelerator_init_log.ansi -Encoding utf8;
    ```

    It will generate the Terraform configuration files in the specified output folder, and also create the Terraform state Azure storage backend configuration.<br/>(The initial bootstrap terraform project is located in `${targetFolderPath}\${genTfOutput}\bootstrap\v7.3.2\alz\local` folder)
2. Start from line 11, Update the generated Terraform argument file (**demo_alz\pwsh_gen_tf\local-output\terraform.tfvars.json**) with additional subscription information that is required for your environment, That is, add addtional `corp` subscription ID like following:

   ```json
   "subscription_ids": {
     "management": "<your-management-subscription-id>",
     "identity": "<your-identity-subscription-id>",
     "connectivity": "<your-connectivity-subscription-id>",
     "security": "<your-security-subscription-id>",
     "corp": "<your-corp-subscription-id>"
    },
    ```

### Run Terraform commands to provision the infrastructure

On the root project folder, first find the correct path of generated Terraform configuration files.

```powershell
$tfPrjPath = "$(Resolve-Path $targetFolderPath/$genTfOutput/local-output)";
```

Copy the generated powershell file ( **`$tfPrjPath\scripts\deploy-local.ps1`** ) script decleared input parameters: `$remote_state_resource_group_name`, `$remote_state_storage_account_name`, `$remote_state_storage_container_name` 's default values, and assign as variables in your current PowerShell session:

```powershell
$remote_state_resource_group_name = "<terraform-resource-group-name>"
$remote_state_storage_account_name = "<terraform-storage-account-name>"
$remote_state_storage_container_name = "<terraform-storage-container-name>"
```

Then, initialize the Terraform state configuration & download accompany module(s) as:<br/>(This command only needs to be run once during each PowerShell session)

```powershell
Invoke-Expression -Command "terraform '-chdir=$tfPrjPath' init -migrate-state -backend-config=resource_group_name=$remote_state_resource_group_name -backend-config=storage_account_name=$remote_state_storage_account_name -backend-config=container_name=$remote_state_storage_container_name '-backend-config=key=terraform.tfstate' -backend-config=use_azuread_auth=true"
```


After that, run Terraform plan and apply commands to provision the infrastructure as **`terraform "-chdir=$tfPrjPath" [sub-command]`**

For example, run following _`plan`_ command to generate the Terraform plan:

```powershell
terraform "-chdir=$tfPrjPath" plan -out=tfplan
```

To create the actual Azure infrastructure service(resources) based on the Terraform plan, run the following _`apply`_ command:

```powershell
terraform "-chdir=$tfPrjPath" apply -auto-approve *>&1 | Tee-Object -FilePath deploy_tf_log.ansi -Encoding utf8
```

---

## Additional script when encountering "Resource already exists" Terraform error

When Terraform apply reports "Resource already exists", use the following script to import the existing resource into the selected Terraform state. First run without `-Execute` to review the candidates and confirm ownership.

```powershell
.\import_existing_resource.ps1 -LogPath .\deploy_tf_log.ansi -ProjectPath $tfPrjPath -Execute
```

Imports can take time. For the bootstrap Azure module, the script also repairs the known tenant role assignment `for_each` expression before importing; this changes the generated module files and is reapplied if they are regenerated.

So if you want to see detailed logs, run the script as:

```powershell
.\import_existing_resource.ps1 -LogPath .\deploy_tf_log.ansi -ProjectPath $tfPrjPath -Execute *>&1 | Tee-Object -FilePath .\import.log -Encoding utf8
```

After running this script, run `terraform plan` and review the proposed changes before applying.