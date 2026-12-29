# Set up the NAS on Azure, step by step

You need an Azure subscription, a Windows laptop and a Discord account.
Do the parts in order. Each part ends with a check, so you know it worked before you go on.

> **This can cost money.** Azure charges for the servers, disks and public address while they exist.
> Look at the prices for your subscription first, and see [Stop the costs](#stop-the-costs) when you are done.

You will use three windows. Look at how the line starts to know where you are:

| Window | The line starts with |
| --- | --- |
| PowerShell on your laptop | `PS C:\Users\...>` |
| The main server | `azureuser@nas-main:~$` |
| Azure Cloud Shell | your name and `[ ~ ]$` |

## Part 1. Make an SSH key on your laptop

The key lets you log in to the servers without a password. In PowerShell:

```powershell
ssh-keygen -t ed25519
Get-Content $env:USERPROFILE\.ssh\id_ed25519.pub
```

If it says that a key already exists, answer `n` and use the key you have.

**Check:** you see one line that starts with `ssh-ed25519`. You need it in Part 2.

## Part 2. Create the servers

1. Open [Azure Cloud Shell](https://shell.azure.com) and choose **Bash**. If it asks, choose to **mount a storage account**.
   Without storage, Cloud Shell deletes your files when the session ends, and Terraform forgets the servers it made.
2. Get the code and make your settings file:

   ```bash
   git clone https://github.com/Dinu-Gunawardhana/linux-nas-backup.git
   cd linux-nas-backup/azure
   cp terraform.tfvars.example terraform.tfvars
   az account show --query id --output tsv
   nano terraform.tfvars
   ```

3. Fill in the three values, then save with Ctrl+O and Enter, and leave with Ctrl+X.
   - `subscription_id` is the line that the `az account show` command printed.
   - `my_ip` is the address you see when you open [ipv4.icanhazip.com](https://ipv4.icanhazip.com) in your laptop's browser.
   - `ssh_public_key` is the line from Part 1.
4. Create everything. Terraform shows a list first. Read it, then type `yes`.

   ```bash
   terraform init
   terraform apply
   ```

**Check:** the last line shows `main_server_address`. Write it down. In the steps below, use it in place of `MAIN_IP`.

## Part 3. Set up the main server

1. In PowerShell on your laptop, log in:

   ```powershell
   ssh azureuser@MAIN_IP
   ```

2. Wait for the first start to finish, then look at the data disk:

   ```bash
   cloud-init status --wait
   df -h /srv/nas
   ```

3. Install everything:

   ```bash
   git clone https://github.com/Dinu-Gunawardhana/linux-nas-backup.git
   cd linux-nas-backup
   sudo bash install.sh
   sudo timedatectl set-timezone Asia/Colombo
   sudo systemctl restart cron
   ```

**Check:** `df` shows a disk of about 16 GB and the installer ends with the word **Installed**, followed by the server's public key.

## Part 4. Log in through Tailscale

Tailscale makes a private connection between your laptop and the main server. It keeps working when your home IP address changes,
and it lets you open the shared folder without putting it on the internet.

1. Install [Tailscale](https://tailscale.com/download) on your laptop and log in.
2. On the main server, install it too. Open the link that it prints and log in with the same account.

   ```bash
   curl -fsSL https://tailscale.com/install.sh | sh
   sudo tailscale up
   ```

**Check:** in a new PowerShell window on your laptop, this prints `nas-main`. Use this name to log in from now on.

```powershell
ssh azureuser@nas-main hostname
```

## Part 5. Connect the two servers

Run these in PowerShell on your laptop. The backup server has no public address, so you go through the main server.

1. Look at the backup disk. It should be about 32 GB.

   ```powershell
   ssh -J azureuser@nas-main azureuser@10.20.1.20 "df -h /srv/backup"
   ```

2. Copy the main server's key to the backup server:

   ```powershell
   ssh azureuser@nas-main "sudo sed 's/^/restrict /' /root/.ssh/nas_backup.pub" | ssh -J azureuser@nas-main azureuser@10.20.1.20 "tr -d '\r' | sudo tee /home/nasbackup/.ssh/authorized_keys"
   ```

**Check:** this prints `nas-backup`. Type `yes` if it asks.

```powershell
ssh -t azureuser@nas-main "sudo ssh -i /root/.ssh/nas_backup nasbackup@10.20.1.20 hostname"
```

## Part 6. Turn on the chat cards

1. In Discord, open a server that you own. Go to **Server Settings > Integrations**, click **Create Webhook**, then **Copy Webhook URL**.
   Keep this address private, because anyone who has it can post in your channel.
2. On the main server, type `sudo nano /etc/nas-backup.conf` and paste the address between the quotes after `WEBHOOK_URL=`.
3. Send a test card, then make the first backup:

   ```bash
   sudo nas-backup test-alert
   sudo nas-backup run
   ```

**Check:** Discord shows a blue test card and a green "Backup finished" card.

## Part 7. Open the shared folder in Windows

1. On the main server, choose a password for the shared folder:

   ```bash
   sudo smbpasswd -a azureuser
   ```

2. In Windows File Explorer, type `\\nas-main\nas` in the address bar.
3. Log in as `azureuser` with the shared folder password, and copy a few files in.

**Check:** run `sudo nas-backup run` again. The card counts your new files.

## Part 8. Prove that it works

A backup is only useful if you can restore from it, so try it.

1. In Windows, delete one of the files you copied to the NAS.
2. On the main server, get it back, using your own file name. It appears in the `restored` folder on the NAS.

   ```bash
   sudo nas-backup restore latest "myfile.txt"
   ```

3. Make a backup fail on purpose. On your laptop, disconnect the backup disk:

   ```powershell
   ssh -J azureuser@nas-main azureuser@10.20.1.20 "sudo umount /srv/backup"
   ```

4. On the main server, run `sudo nas-backup run`.
5. On your laptop, connect the disk again:

   ```powershell
   ssh -J azureuser@nas-main azureuser@10.20.1.20 "sudo mount /srv/backup"
   ```

**Check:** Discord shows a red "Backup failed" card with the reason.

Take screenshots of the shared folder, the cards and the output of `sudo nas-backup list`.
Hide the webhook address, your IP address and your subscription ID if they are visible.

## Stop the costs

**To pause**, stop both servers in Cloud Shell. You still pay for the disks and the public address.

```bash
az vm deallocate --resource-group rg-linux-nas --name nas-main
az vm deallocate --resource-group rg-linux-nas --name nas-backup
```

Use `az vm start` with the same names to start them again.

**To finish**, delete everything, including the files on both servers:

```bash
cd ~/linux-nas-backup/azure
terraform destroy
```

If Cloud Shell has lost your files, use this instead. It deletes the whole `rg-linux-nas` group and nothing else:

```bash
az group delete --name rg-linux-nas
```

## If something goes wrong

- **`terraform apply` says that a size is not available.** The region is full, or your subscription cannot use it.
  List the regions that a student subscription allows, and the small sizes in each one:

  ```bash
  for region in $(az policy assignment list --query "[].parameters.listOfAllowedLocations.value[]" -o tsv | sort -u); do
    echo "== $region"
    az vm list-skus --location "$region" --resource-type virtualMachines \
      --query "[?contains(['Standard_B1s','Standard_B2ats_v2'], name)].name" -o tsv | sort -u
  done
  ```

  Run `terraform destroy`, add for example `location = "indiasouthcentral"` to `terraform.tfvars`, and run `terraform apply` again.
- **SSH times out before Tailscale is set up.** Your home IP address has probably changed. Run this in Cloud Shell with the new address:

  ```bash
  az network nsg rule update --resource-group rg-linux-nas --nsg-name nas-main-firewall --name allow-ssh --source-address-prefixes NEW_IP
  ```

- **Something else.** `journalctl -t nas-backup` on the main server shows what the script did.
