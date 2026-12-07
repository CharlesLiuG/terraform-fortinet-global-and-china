import os
import json
import logging
import time
import base64
import urllib
import requests
import re
import uuid
import ipaddress

import boto3
import botocore
from botocore.exceptions import ClientError

class NetworkInterface:
    def __init__(self):
        self.logger = logging.getLogger("lambda")
        self.ec2_client = boto3.client("ec2")
        self.s3_client = boto3.client("s3")
        self.s3_bucket_name = os.getenv("lic_s3_name")
        self.intf_track_file_name = "intf_track.json"

    def main(self, event):
        self.logger.info(f"Do interface config")
        self.logger.info(f"Event detail:: {event}")
        self.fgt_vm_id = event["detail"]["EC2InstanceId"]
        detail_type = event["detail-type"]
        self.instance_detail = self.ec2_client.describe_instances(InstanceIds=[self.fgt_vm_id])
        self.logger.info(f"Instance detail:: {self.instance_detail}")
        self.fgt_vm_intfs = {}
        for intf in self.instance_detail['Reservations'][0]['Instances'][0]['NetworkInterfaces']:
            cur_device_index = str(intf.get("Attachment").get("DeviceIndex"))
            self.fgt_vm_intfs[cur_device_index] = intf
        self.logger.info(f"FGT interfaces: {self.fgt_vm_intfs}")

        if detail_type == "EC2 Instance-launch Lifecycle Action":
            self.do_launch()
            self.bind_pool_eip()
        elif detail_type == "EC2 Instance-terminate Lifecycle Action":
            self.do_terminate()
        if detail_type == "EC2 Instance Launch Successful":
            self.save_intf()
            return
        else:
            self.logger.info(f"Can not identify detail-type: {detail_type}")
            return
        
        self.complete_lifecycle(event)

    def do_launch(self):
        self.logger.info(f"Do launch fgt vm instance: {self.fgt_vm_id}")
        intf_setting = json.loads(os.getenv('network_interfaces'))
        self.logger.info(f"Network configuration: {intf_setting}")
        fgt_az = self.instance_detail['Reservations'][0]['Instances'][0]['Placement']['AvailabilityZone']
        for intf_name, intf_conf in intf_setting.items():
            # Ignore if the interface already exist
            if str(intf_conf["device_index"]) in self.fgt_vm_intfs:
                continue
            # Create interface
            cur_intf_id = self.create_interface(intf_name, intf_conf, fgt_az)
            if cur_intf_id == None:
                continue
            # Attach the interface to FortiGate VM instance
            attach_id = self.attach_intf(cur_intf_id, intf_conf["device_index"])
            if attach_id == None:
                self.delete_interface(cur_intf_id)
                continue
            self.set_delete_on_termination(cur_intf_id, attach_id)
            # Create and associate Public IP if needed
            if "enable_public_ip" in intf_conf and intf_conf["enable_public_ip"] :
                self.associate_pub_ip(cur_intf_id, intf_conf)

    def bind_pool_eip(self):
        """Bind a free EIP of the pool (tag fgt-eip-pool = <asg>) to the management ENI (device_index 0).
        Without a free EIP the instance keeps its auto-assigned public IP."""
        pool = os.getenv("fgt_eip_pool", "")
        if not pool:
            return
        intf = self.fgt_vm_intfs.get("0")
        if not intf:
            self.logger.error("No device_index 0 interface, skip EIP binding.")
            return
        eni_id = intf["NetworkInterfaceId"]
        addrs = self.ec2_client.describe_addresses(Filters=[{"Name": "tag:fgt-eip-pool", "Values": [pool]}])["Addresses"]
        for addr in addrs:
            if addr.get("NetworkInterfaceId") == eni_id:
                self.logger.info(f"EIP {addr['PublicIp']} already on {eni_id}")
                return
        for addr in sorted(addrs, key=lambda a: a["PublicIp"]):
            if addr.get("AssociationId"):
                continue
            try:
                # AllowReassociation=False: two Lambdas racing for the same EIP, the second one fails and tries the next
                self.ec2_client.associate_address(AllocationId=addr["AllocationId"], NetworkInterfaceId=eni_id,
                                                  AllowReassociation=False)
                self.logger.info(f"Bound pool EIP {addr['PublicIp']} to {eni_id}")
                return
            except ClientError as e:
                self.logger.info(f"EIP {addr['PublicIp']} not available: {e.response['Error']['Code']}")
        self.logger.error(f"No free EIP in pool {pool}, keep the auto-assigned public IP.")

    def do_terminate(self):
        self.logger.info(f"Do terminate fgt vm instance: {self.fgt_vm_id}")
        intf_track_dict = self.get_intf()
        cur_fgt_intf_dict = intf_track_dict.get(self.fgt_vm_id, {})
        # Merge intfs info
        for d_index, intf in cur_fgt_intf_dict.items():
            if d_index not in self.fgt_vm_intfs:
                self.logger.info(f"Add interface index: {d_index}")
                self.fgt_vm_intfs[d_index] = intf
        self.logger.info(f"Merged interface: {self.fgt_vm_intfs}")
        for d_index, intf in self.fgt_vm_intfs.items():
            if str(d_index) == "0":
                continue
            self.clean_up_intf(intf)
        self.remove_intf()

    def clean_up_intf(self, intf):
        self.logger.info(f"Clean up interface: {intf}")
        ## Release EIP if exist
        try:
            if "Association" in intf:
                pub_ip = intf["Association"].get("PublicIp")
                addr = self.ec2_client.describe_addresses(PublicIps=[pub_ip])
                tags = {t["Key"]: t["Value"] for t in addr.get('Addresses')[0].get('Tags', [])}
                if tags.get("fgt-eip-pool"):
                    self.logger.info(f"Keep pool EIP: {pub_ip}")
                    raise StopIteration
                self.logger.info(f"Release EIP: {pub_ip}")
                association_id = addr.get('Addresses')[0].get('AssociationId')
                allocation_id = addr.get('Addresses')[0].get('AllocationId')
                if association_id:
                    self.ec2_client.disassociate_address(AssociationId=association_id)
                if allocation_id:
                    self.ec2_client.release_address(AllocationId=allocation_id)
        except StopIteration:
            pass
        except Exception as e:
            self.logger.info(f"Failed in release EIP: {e}")
        ## Delete interface if DeleteOnTermination is False
        try:
            if not (intf.get("Attachment").get("DeleteOnTermination")):
                attach_id = intf.get("Attachment").get("AttachmentId")
                intf_id = intf.get("NetworkInterfaceId")
                response = self.ec2_client.detach_network_interface(AttachmentId = attach_id)
                max_try = 10
                detached = False
                for i in range(max_try):
                    self.logger.info(f"Check interface status try: {i}")
                    cur_intf_des = self.ec2_client.describe_network_interfaces(NetworkInterfaceIds=[intf_id]).get("NetworkInterfaces")[0]
                    self.logger.info(f"Current network interface detail: {cur_intf_des}")#!!!
                    if "Attachment" not in cur_intf_des or cur_intf_des.get("Attachment").get("Status") == "detached":
                        detached = True
                        break
                    time.sleep(1)
                if detached:
                    self.delete_interface(intf_id)
                else:
                    self.logger.error(f"Could not detach network interface: {intf_id}")
        except Exception as e:
            self.logger.info(f"Failed in delete interface: {e}")

    def save_intf(self):
        self.lock_intf_track_file()
        try:
            intf_track_dict = self.get_intf_track_dict()
            if intf_track_dict != None:
                intf_track_dict[self.fgt_vm_id] = self.fgt_vm_intfs
                self.update_intf_track_file(intf_track_dict)
        except Exception as e:
            self.logger.error(f"Exception when save interface track file: {e}")
        self.unlock_intf_track_file()

    def remove_intf(self):
        self.lock_intf_track_file()
        try:
            intf_track_dict = self.get_intf_track_dict()
            if intf_track_dict != None:
                intf_track_dict.pop(self.fgt_vm_id, None)
                self.update_intf_track_file(intf_track_dict)
        except Exception as e:
            self.logger.error(f"Exception when remove instance record from interface track file: {e}")
        self.unlock_intf_track_file()

    def get_intf(self):
        self.lock_intf_track_file()
        try:
            intf_track_dict = self.get_intf_track_dict()
            if intf_track_dict == None:
                intf_track_dict = {}
        except Exception as e:
            self.logger.error(f"Exception when get interface track file: {e}")
        self.unlock_intf_track_file()
        return intf_track_dict

    def create_interface(self, intf_name, intf_conf, fgt_az):
        self.logger.info(f"Create interface: {intf_name}")
        try:
            private_ips = []
            if "private_ips" in intf_conf:
                primary_set = True
                for cur_ip in intf_conf["private_ips"]:
                    cur_dic = {
                        'Primary': primary_set,
                        'PrivateIpAddress': cur_ip
                    }
                    private_ips.append(cur_dic)
                    primary_set = False
            subnet_id = intf_conf["subnet_id_map"].get(fgt_az)
            if not subnet_id:
                self.logger.error(f"Could not get the Subnet ID of AZ: {fgt_az}")
                return None
            intf = self.ec2_client.create_network_interface(
                Description        = intf_conf["description"] if "description" in intf_conf else "",
                SubnetId           = subnet_id, 
                Groups             = intf_conf["security_groups"] if "security_groups" in intf_conf else [],
                PrivateIpAddresses = private_ips
            )
            intf_id = intf['NetworkInterface']['NetworkInterfaceId']
            return intf_id
        except ClientError as e:
            self.logger.error(f"Error creating network interface: {e.response['Error']['Code']}")
            return None

    def attach_intf(self, cur_intf_id, device_index):
        self.logger.info(f"Attach interface: {cur_intf_id}, device index: {device_index}")
        try:
            attach_intf = self.ec2_client.attach_network_interface(
                DeviceIndex        = device_index,
                InstanceId         = self.fgt_vm_id,
                NetworkInterfaceId = cur_intf_id
            )
            attach_intf_id = attach_intf['AttachmentId']
            return attach_intf_id
        except ClientError as e:
            self.logger.error(f"Error attaching network interface {cur_intf_id}: {e.response['Error']['Code']}")
            return None

    def set_delete_on_termination(self, cur_intf_id, attach_id):
        self.logger.info(f"Set DeleteOnTermination for interface: {cur_intf_id}.")
        try:
            self.ec2_client.modify_network_interface_attribute(
                NetworkInterfaceId        = cur_intf_id,
                Attachment={
                    'AttachmentId': attach_id,
                    'DeleteOnTermination': True
                }
            )
        except ClientError as e:
            self.logger.error(f"Error attaching network interface {cur_intf_id}: {e.response['Error']['Code']}")

    def associate_pub_ip(self, cur_intf_id, intf_conf):
        self.logger.info(f"Associate public ip: {cur_intf_id}.")
        eip_id = ""
        if "existing_eip_id" in intf_conf:
            eip_id = intf_conf["existing_eip_id"]
        else:
            try:
                if "public_ipv4_pool" in intf_conf:
                    public_ip_allocation = self.ec2_client.allocate_address(
                        Domain         = 'vpc',
                        PublicIpv4Pool = intf_conf["public_ipv4_pool"],
                    )
                else:
                    public_ip_allocation = self.ec2_client.allocate_address(
                        Domain         = 'vpc',
                    )
                eip_id = public_ip_allocation['AllocationId']
            except ClientError as e:
                self.logger.error(f"Error creating Elastic IP address : {e.response['Error']['Code']}")
                return None
        try:
            associate_pub_ip = self.ec2_client.associate_address(
                AllocationId       = eip_id,
                NetworkInterfaceId = cur_intf_id
            )
            associate_pub_ip_id = associate_pub_ip['AssociationId']
            return associate_pub_ip_id
        except ClientError as e:
            self.logger.error(f"Error associate network interface {cur_intf_id} and Elastic IP {eip_id} : {e.response['Error']['Code']}")
            self.ec2_client.release_address(AllocationId = eip_id)
            return None

    def delete_interface(self, cur_intf_id):
        self.logger.info(f"Delete interface: {cur_intf_id}.")
        response = ""
        try:
            response = self.ec2_client.delete_network_interface(NetworkInterfaceId=cur_intf_id)
        except ClientError as e:
            self.logger.error(f"Error deleting network interface {cur_intf_id}: {e.response['Error']['Code']}, response: {response}")

    def complete_lifecycle(self, event):
        self.logger.info(f"Complete lifecycle action.")
        self.logger.info(f"Event in complete lifecycle: {event}")
        asg_client = boto3.client('autoscaling')
        event_detail = event["detail"]
        try:
            asg_client.complete_lifecycle_action(
                LifecycleHookName=event_detail.get('LifecycleHookName', ""),
                AutoScalingGroupName=event_detail.get('AutoScalingGroupName', ""),
                LifecycleActionToken=event_detail.get('LifecycleActionToken', ""),
                LifecycleActionResult='CONTINUE'
            )
        except ClientError as e:
            self.logger.error(f"Error completing life cycle hook for instance: {e.response['Error']['Code']}")

    def lock_intf_track_file(self):
        self.logger.info("Lock interface track file from S3 bucket.")
        self.lock_id = str(uuid.uuid1())
        b_succ = False
        # Get tagging
        max_loop = 60
        go_next = False
        for i in range(max_loop):
            try:
                b_exist = self.check_object_exist()
                if not b_exist:
                    self.create_intf_track_file()
                    break
                response = self.s3_client.get_object_tagging(Bucket=self.s3_bucket_name, Key=self.intf_track_file_name)
                self.logger.info(f"Get object tagging response: {response}")
                intf_track_tags = response.get("TagSet")

                locked_by_other = False
                for tag in intf_track_tags:
                    if tag["Key"] == 'lock_id' and tag["Value"]:
                        # self.logger.info(f"Inteface track file is been used, lock_id: {tag["Value"]}, wait for 2 second count: {i}")
                        locked_by_other = True
                        break
                if locked_by_other:
                    time.sleep(2)
                    continue
                go_next = True
                break
            except botocore.exceptions.ClientError as e:
                self.logger.info(f"Could not get tags of  file {self.intf_track_file_name}: {e}")
                self.create_intf_track_file()
                break
        
        # Update tagging
        if go_next:
            try:
                response = self.s3_client.put_object_tagging(
                    Bucket=self.s3_bucket_name, 
                    Key=self.intf_track_file_name,
                    Tagging={
                        'TagSet': [
                            {
                                'Key': 'lock_id',
                                'Value': self.lock_id
                            },
                        ]
                    })
            except botocore.exceptions.ClientError as e:
                self.logger.info(f"Could not get tags of  file {self.intf_track_file_name}: {e}")
        # Check lock success
        b_succ = self.check_lock_status("lock")
        if b_succ:
            self.logger.info(f"Lock interface track file sussess: {self.lock_id}")

        return b_succ

    def unlock_intf_track_file(self):
        self.logger.info("Unlock interface track file from S3 bucket.")
        b_succ = False
        # Get tagging
        go_next = True
        try:
            response = self.s3_client.get_object_tagging(Bucket=self.s3_bucket_name, Key=self.intf_track_file_name)
            self.logger.info(f"Get object tagging response: {response}")
            intf_track_tags = response.get("TagSet")
            if not intf_track_tags:
                self.logger.error(f"Can not find lock info in tags.")
            else:
                locked_by_other = False
                for tag in intf_track_tags:
                    if tag["Key"] == 'lock_id':
                        if not tag["Value"] or tag["Value"] != self.lock_id:
                            vl = tag["Value"]
                            self.logger.error(f"Interface track file is not locked or locked by others: {vl}")
                            go_next = False
                            break
        except botocore.exceptions.ClientError as e:
            self.logger.info(f"Could not get tags of file {self.intf_track_file_name}: {e}")
            go_next = False
        
        # Update tagging
        if go_next:
            try:
                response = self.s3_client.put_object_tagging(
                    Bucket=self.s3_bucket_name, 
                    Key=self.intf_track_file_name,
                    Tagging={
                        'TagSet': [
                            {
                                'Key': 'lock_id',
                                'Value': ""
                            },
                        ]
                    })
                b_succ = True
            except botocore.exceptions.ClientError as e:
                self.logger.info(f"Could not get tags of file {self.intf_track_file_name}: {e}")
        # Check unlock success
        b_succ = self.check_lock_status("unlock")
        if b_succ:
            self.logger.info(f"Unlock interface track file sussess: {self.lock_id}")
        return b_succ

    def check_lock_status(self, status):
        status_value = ""
        if status == "lock":
            status_value = self.lock_id
        b_succ = False
        try:
            response = self.s3_client.get_object_tagging(Bucket=self.s3_bucket_name, Key=self.intf_track_file_name)
            intf_track_tags = response.get("TagSet")
            if not intf_track_tags:
                self.logger.error(f"Did not lock the file.")
            else:
                for tag in intf_track_tags:
                    if tag["Key"] == 'lock_id':
                        if tag["Value"] == status_value:
                            b_succ = True
                            break
        except botocore.exceptions.ClientError as e:
            self.logger.info(f"Could not get tags of file {self.intf_track_file_name}: {e}")
        return b_succ

    def create_intf_track_file(self):
        self.logger.info("Create interface track file on S3 bucket.")
        intf_track_dict = {}

        return self.update_intf_track_file(intf_track_dict)

    def update_intf_track_file(self, intf_track_dict):
        self.logger.info("Update interface track file.")
        self.logger.info(f"Update interface track file content.: {intf_track_dict}")
        file_body = json.dumps(intf_track_dict, default=str)
        b_succ = False
        try:
            response = self.s3_client.put_object(
                Bucket=self.s3_bucket_name, 
                Key=self.intf_track_file_name, 
                Body=file_body,
                Tagging=f"lock_id={self.lock_id}"
                )
            self.logger.info(f"Save object response: {response}")
            b_succ = True
        except Exception as err:
            self.logger.error(f"Could not save S3 object: {err}")
        return b_succ

    def get_intf_track_dict(self):
        self.logger.info("Get interface track file from S3 bucket.")
        intf_track_dict = {}
        try:
            response = self.s3_client.get_object(Bucket=self.s3_bucket_name, Key=self.intf_track_file_name)
            intf_track_dict = json.loads(response.get("Body").read())
            if intf_track_dict == None or intf_track_dict == "":
                self.logger.info(f"File {self.intf_track_file_name} is not been created.")
                return None
        except botocore.exceptions.ClientError as e:
            self.logger.info(f"Could not get file {self.intf_track_file_name}: {e}")
        return intf_track_dict

    def check_object_exist(self):
        b_exist = True
        try:
            # self.s3_client.Object(self.s3_bucket_name, self.intf_track_file_name).load()
            response = self.s3_client.get_object(Bucket=self.s3_bucket_name, Key=self.intf_track_file_name)
        except botocore.exceptions.ClientError as e:
            if e.response['Error']['Code'] == "404":
                b_exist = False
        return b_exist

class FgtConf:
    def __init__(self, event):
        self.logger = logging.getLogger("lambda")
        self.ec2_client = boto3.client("ec2")
        self.s3_client = boto3.client("s3")
        self.dynamodb_client = boto3.client("dynamodb")

        self.logger.info(f"Do FGT config.")
        self.logger.info(f"Event detail:: {event}")
        self.fgt_vm_id = event["detail"]["EC2InstanceId"]
        self.detail_type = event["detail-type"]
        self.cookie = {}
        self.lic_track_file_name = "asg-fgt-lic-track.json"
        self.dynamodb_table_name = os.getenv("dynamodb_table_name")
        # FGSP (system standalone-cluster) session sync + standalone-config-sync
        self.enable_fgsp = os.getenv("enable_fgt_fgsp") == "true"
        self.fgsp_password = os.getenv("fgt_fgsp_password", "")
        self.fgsp_group_name = os.getenv("fgt_fgsp_group_name", "fgt-asg-fgsp")
        self.fgsp_group_id = int(os.getenv("fgt_fgsp_group_id", "1"))
        self.fgsp_sync_device_index = int(os.getenv("fgt_fgsp_sync_device_index", "2"))
        self.fgsp_subnet_gw_cache = {}
        # GWLB target group of type ip: register the IP of the to_gwlb interface (port2)
        self.gwlb_tgp_arn = os.getenv("gwlb_tgp_arn", "")
        self.elb_client = boto3.client("elbv2") if self.gwlb_tgp_arn else None
        self.fgt_login_port_number = os.getenv("fgt_login_port_number")

    def main(self):
        if self.detail_type == "EC2 Instance Launch Successful":
            self.do_launch()
        elif self.detail_type == "EC2 Instance-terminate Lifecycle Action":
            self.do_terminate()
        else:
            self.logger.debug(f"Can not identify detail-type: {self.detail_type}")
            return
    
    def do_launch(self):
        self.logger.info("Do launch envent.")
        instance_detail = self.ec2_client.describe_instances(InstanceIds=[self.fgt_vm_id])
        self.logger.info(f"Instance detail:: {instance_detail}")
        # Get public IP
        self.fgt_public_ip = self.get_public_ip(instance_detail['Reservations'][0]['Instances'][0])
        if not self.fgt_public_ip:
            self.logger.error("Can not find public IP.")
            return
        # Change password
        b_succ = self.change_password()
        if not b_succ:
            self.logger.error(f"Could not change password.")
            return
        # Upload license
        need_license = os.getenv("need_license") == "true"
        if need_license:
            self.s3_bucket_name = os.getenv("lic_s3_name")
            self.upload_license()

        # Update in Dynamo DB
        self.add_asg_instance_dydb(self.fgt_vm_id)

        # Configure the FortiGate instance
        time.sleep(10)
        self.intf_setting = json.loads(os.getenv('network_interfaces'))
        self.logger.info(f"Network configuration: {self.intf_setting}")
        self.fgt_instance = instance_detail['Reservations'][0]['Instances'][0]
        self.fgt_az = self.fgt_instance['Placement']['AvailabilityZone']

        config_content = self.gen_config_content()
        b_connected = self.connect_to_fgt_http(True)
        if b_connected:
            b_succ = self.upload_config(config_content)
        else:
            self.logger.error(f"Could not http connect to FortiGate {self.fgt_public_ip}")
            return

        # Tell the existing members about this new FGSP peer
        if self.enable_fgsp and b_succ:
            self.fgsp_push_peers_to_others()

        # Put the data port into the GWLB target group after GENEVE is configured
        if b_succ:
            self.gwlb_target("register", self.fgt_instance)
        else:
            self.logger.error("Configuration upload failed, the instance is not registered in the GWLB target group.")
        
    def do_terminate(self):
        self.logger.info("Do terminate envent.")
        need_license = os.getenv("need_license")
        if need_license:
            self.s3_bucket_name = os.getenv("lic_s3_name")
            self.release_lic()
        # Update in Dynamo DB
        self.remove_asg_instance_dydb(self.fgt_vm_id)
        if self.enable_fgsp:
            self.fgsp_leave()

# Instance information
    def get_public_ip(self, instance):
        rst = instance.get('PublicIpAddress')
        if not rst:
            for intf in instance['NetworkInterfaces']:
                if "Association" not in intf or "PublicIp" not in intf.get("Association"):
                    continue
                cur_public_ip = intf.get("Association").get("PublicIp")
                if cur_public_ip:
                    rst = cur_public_ip
                    break
        return rst

# License
    def upload_license(self):
        # Get license, license_type: "token", "file"; license_content：token if license_type is token, file name if license_type is file
        license_type, license_content, lic_track_dict = self.get_license()
        self.logger.info(f"Current lic info: lic type: {license_type}, lic content: {license_content}, lic track dic: {lic_track_dict}.")
        if license_type == "":
            self.logger.error(f"Could not get license!")
            return

        # Upload license
        b_connected = self.connect_to_fgt_http()
        if not b_connected:
            self.logger.error(f"Could not http connect to FortiGate {self.fgt_public_ip}")
            return
        if license_type == "token":
            b_succ = self.upload_license_token_http(license_content)
        elif license_type == "file":
            lic_file_content = self.get_lic_file_content(license_content)
            b_succ = self.upload_license_file_http(lic_file_content)
        
        # Update license track file if upload license successfully
        if b_succ:
            self.logger.info("Upload license file success.")
        else:
            self.logger.error(f"Could not active license!")
            self.release_lic()
            return

    def get_license(self):
        self.logger.info("Get next available license.")
        b_locked = self.lock_lic_track_file()
        if not b_locked:
            return "", "", ""
        try:
            go_next = True
            license_type = ""
            license_content = ""
            if self.s3_bucket_name == "":
                go_next = False
            if go_next:
                # Check whether license track file exist or not
                lic_track_dict = self.get_lic_track_dict()

                if not lic_track_dict:
                    go_next = False
            if go_next:
                b_find = False
                if "file" in lic_track_dict:
                    if "available" in lic_track_dict["file"] and lic_track_dict["file"]["available"]:
                        license_type  = "file"
                        license_content = lic_track_dict["file"]["available"][0]
                        b_find = True

                if not b_find and "token" in lic_track_dict:
                    if "available" in lic_track_dict["token"] and lic_track_dict["token"]["available"]:
                        license_type  = "token"
                        license_content = lic_track_dict["token"]["available"][0]
                        b_find = True        
                if b_find:
                    self.logger.info(f"Before update license track file content: {lic_track_dict}")
                    lic_track_dict[license_type]["available"].remove(license_content)
                    lic_track_dict[license_type]["used"][self.fgt_vm_id] = license_content
                    self.update_lic_track_file(lic_track_dict)
        except Exception as e:
            self.logger.error(f"Exception when get license from license track file: {e}")
        self.unlock_lic_track_file()
        return license_type, license_content, lic_track_dict

    def update_lic_track_file(self, lic_track_dict):
        self.logger.info("Update license track file.")
        self.logger.info(f"Update license track file content.: {lic_track_dict}")
        file_body = json.dumps(lic_track_dict)
        b_succ = False
        try:
            response = self.s3_client.put_object(
                Bucket=self.s3_bucket_name, 
                Key=self.lic_track_file_name, 
                Body=file_body,
                Tagging=f"lock_id={self.lock_id}"
                )
            self.logger.info(f"Save object response: {response}")
            b_succ = True
        except Exception as err:
            self.logger.error(f"Could not save S3 object: {err}")
        return b_succ
        
    def get_lic_track_dict(self):
        self.logger.info("Get license track file from S3 bucket.")
        lic_track_dict = {}
        try:
            response = self.s3_client.get_object(Bucket=self.s3_bucket_name, Key=self.lic_track_file_name)
            lic_track_dict = json.loads(response.get("Body").read())
            if not lic_track_dict:
                self.logger.info(f"File {self.lic_track_file_name} is not been created.")
                return
            else:
                lic_track_dict = self.refresh_lic_track_dic(lic_track_dict)
        except botocore.exceptions.ClientError as e:
            self.logger.info(f"Could not get file {self.lic_track_file_name}: {e}")
        return lic_track_dict

    def create_lic_track_file(self):
        self.logger.info("Create license track file on S3 bucket.")
        lic_track_dict = {
            "token": {
                "available": [],
                "used": {}
            },
            "file": {
                "available": [],
                "used": {}
            }
        }
        
        # try:
        #     response = self.s3_client.list_objects(Bucket=self.s3_bucket_name)
        # except botocore.exceptions.NoSuchBucket as e:
        #     self.logger.error(f"Could not get S3 bucket: {e}")
        #     return {}

        # file_list = response["Contents"]
        # for item in file_list:
        #     file_name = item["Key"]
        #     if file_name.endswith(".lic"):
        #         lic_track_dict["file"]["available"].append(file_name)
        #     elif file_name.endswith(".json"):
        #         response = self.s3_client.get_object(Bucket=self.s3_bucket_name, Key=file_name)
        #         file_content = json.loads(response.get("Body").read())
        #         if type(file_content) is list:
        #             lic_track_dict["token"]["available"] = file_content
        #     else:
        #         self.logger.info(f"Unknown file type: {file_name}")

        return self.update_lic_track_file(lic_track_dict)

    def refresh_lic_track_dic(self, lic_track_dict):
        self.logger.info(f"Refresh lic track file: {lic_track_dict}")
        try:
            response = self.s3_client.list_objects(Bucket=self.s3_bucket_name)
        except botocore.exceptions.NoSuchBucket as e:
            self.logger.error(f"Could not get S3 bucket: {e}")
            return {}

        new_lic_track_dict = {
            "token": {
                "available": [],
                "used": {}
            },
            "file": {
                "available": [],
                "used": {}
            }
        }
        file_list = response["Contents"]
        has_change = False
        unknow_file_list = []
        for item in file_list:
            file_name = item["Key"]
            if file_name == self.lic_track_file_name:
                continue
            if file_name.endswith(".lic"):
                bfind = False
                file_available = lic_track_dict["file"]["available"]
                file_used = lic_track_dict["file"]["used"]
                if file_used:
                    for k, v in file_used.items():
                        if v == file_name:
                            new_lic_track_dict["file"]["used"][k] = v
                            file_used.pop(k)
                            bfind = True
                            break
                if not bfind:
                    new_lic_track_dict["file"]["available"].append(file_name)
                    if file_available and file_name in file_available:
                        file_available.remove(file_name)
                    else:
                        has_change = True

            elif file_name.endswith(".json"):
                response = self.s3_client.get_object(Bucket=self.s3_bucket_name, Key=file_name)
                file_content = json.loads(response.get("Body").read())
                if type(file_content) is list:
                    for token in file_content:
                        bfind = False
                        token_available = lic_track_dict["token"]["available"]
                        token_used = lic_track_dict["token"]["used"]
                        if token_used:
                            for k, v in token_used.items():
                                if v == token:
                                    new_lic_track_dict["token"]["used"][k] = v
                                    token_used.pop(k)
                                    bfind = True
                                    break
                        if not bfind:
                            new_lic_track_dict["token"]["available"].append(token)
                            if token_available and token in token_available:
                                token_available.remove(token)
                            else:
                                has_change = True
            else:
                unknow_file_list.append(file_name)

        if has_change or lic_track_dict["token"]["available"] or lic_track_dict["token"]["used"] or lic_track_dict["file"]["available"] or lic_track_dict["file"]["used"]:
            has_change = True
        self.logger.info(f"Unknown file type list: {unknow_file_list}")
        if has_change:
            self.logger.info(f"has change, refresh in S3 bucket: {unknow_file_list}")
            self.update_lic_track_file(new_lic_track_dict)
        return new_lic_track_dict

    def get_lic_file_content(self, license_content):
        try:
            response = self.s3_client.get_object(
                Bucket=self.s3_bucket_name,
                Key=license_content
            )
            lic_file_content = response.get("Body").read().decode('utf-8') 
        except ClientError as e:
            self.logger.error(f"Could not get S3 object: {e}")
        return lic_file_content

    def release_lic(self):
        b_locked = self.lock_lic_track_file()
        if not b_locked:
            return
        try:
            # Get license track file
            lic_track_dict = self.get_lic_track_dict()
            if not lic_track_dict:
                return
            # Update license track file
            b_updated = False
            self.logger.info(f"Before update license track file content: {lic_track_dict}")
            for content_dic in lic_track_dict.values():
                if self.fgt_vm_id in content_dic["used"]:
                    b_updated = True
                    lic_content = content_dic["used"].pop(self.fgt_vm_id)
                    content_dic["available"].append(lic_content)
                    break
            # Upload license track file to S3 bucket
            if not b_updated:
                self.logger.info(f"Did not find instance id in license track file: {self.fgt_vm_id}")
            else:
                self.update_lic_track_file(lic_track_dict)
        except Exception as e:
            self.logger.error(f"Exception when release instance to available in interface track file: {e}")
        self.unlock_lic_track_file()

    def lock_lic_track_file(self):
        self.logger.info("Lock license track file from S3 bucket.")
        self.lock_id = str(uuid.uuid1())
        b_succ = False
        # Get tagging
        max_loop = 60
        go_next = False
        for i in range(max_loop):
            try:
                b_exist = self.check_object_exist()
                if not b_exist:
                    self.create_lic_track_file()
                    break
                response = self.s3_client.get_object_tagging(Bucket=self.s3_bucket_name, Key=self.lic_track_file_name)
                self.logger.info(f"Get object tagging response: {response}")
                lic_track_tags = response.get("TagSet")
                if not lic_track_tags:
                    self.logger.info(f"Lic track file tags is empty: {lic_track_tags}")
                    self.create_lic_track_file()
                    break
                else:
                    locked_by_other = False
                    for tag in lic_track_tags:
                        if tag["Key"] == 'lock_id' and tag["Value"]:
                            # self.logger.info(f"Lic track file is been used, lock_id: {tag["Value"]}, wait for 2 second count: {i}")
                            locked_by_other = True
                            break
                    if locked_by_other:
                        time.sleep(2)
                        continue
                    go_next = True
                    break
            except botocore.exceptions.ClientError as e:
                self.logger.info(f"Could not get tags of  file {self.lic_track_file_name}: {e}")
                self.create_lic_track_file()
                break
        
        # Update tagging
        if go_next:
            try:
                response = self.s3_client.put_object_tagging(
                    Bucket=self.s3_bucket_name, 
                    Key=self.lic_track_file_name,
                    Tagging={
                        'TagSet': [
                            {
                                'Key': 'lock_id',
                                'Value': self.lock_id
                            },
                        ]
                    })
            except botocore.exceptions.ClientError as e:
                self.logger.info(f"Could not get tags of  file {self.lic_track_file_name}: {e}")
        # Check lock success
        b_succ = self.check_lock_status("lock")
        if b_succ:
            self.logger.info(f"Lock license track file sussess: {self.lock_id}")

        return b_succ

    def unlock_lic_track_file(self):
        self.logger.info("Unlock license track file from S3 bucket.")
        b_succ = False
        # Get tagging
        go_next = True
        try:
            response = self.s3_client.get_object_tagging(Bucket=self.s3_bucket_name, Key=self.lic_track_file_name)
            self.logger.info(f"Get object tagging response: {response}")
            lic_track_tags = response.get("TagSet")
            if not lic_track_tags:
                self.logger.error(f"Can not find lock info in tags.")
            else:
                locked_by_other = False
                for tag in lic_track_tags:
                    if tag["Key"] == 'lock_id':
                        if not tag["Value"] or tag["Value"] != self.lock_id:
                            vl = tag["Value"]
                            self.logger.error(f"Lic track file is not locked or locked by others: {vl}")
                            go_next = False
                            break
        except botocore.exceptions.ClientError as e:
            self.logger.info(f"Could not get tags of file {self.lic_track_file_name}: {e}")
            go_next = False
        
        # Update tagging
        if go_next:
            try:
                response = self.s3_client.put_object_tagging(
                    Bucket=self.s3_bucket_name, 
                    Key=self.lic_track_file_name,
                    Tagging={
                        'TagSet': [
                            {
                                'Key': 'lock_id',
                                'Value': ""
                            },
                        ]
                    })
                b_succ = True
            except botocore.exceptions.ClientError as e:
                self.logger.info(f"Could not get tags of file {self.lic_track_file_name}: {e}")
        # Check unlock success
        b_succ = self.check_lock_status("unlock")
        if b_succ:
            self.logger.info(f"Unlock license track file sussess: {self.lock_id}")
        return b_succ

    def check_lock_status(self, status):
        status_value = ""
        if status == "lock":
            status_value = self.lock_id
        b_succ = False
        try:
            response = self.s3_client.get_object_tagging(Bucket=self.s3_bucket_name, Key=self.lic_track_file_name)
            lic_track_tags = response.get("TagSet")
            if not lic_track_tags:
                self.logger.error(f"Did not lock the file.")
            else:
                for tag in lic_track_tags:
                    if tag["Key"] == 'lock_id':
                        if tag["Value"] == status_value:
                            b_succ = True
                            break
        except botocore.exceptions.ClientError as e:
            self.logger.info(f"Could not get tags of file {self.lic_track_file_name}: {e}")
        return b_succ

    def check_object_exist(self):
        b_exist = True
        try:
            # s3.Object(self.s3_bucket_name, self.lic_track_file_name).load()
            response = self.s3_client.get_object(Bucket=self.s3_bucket_name, Key=self.lic_track_file_name)
        except botocore.exceptions.ClientError as e:
            if e.response['Error']['Code'] == "404":
                b_exist = False
        return b_exist

# FortiGate instances infomation of ASG
    def get_asg_instance_list_dydb(self):
        self.logger.info("Get instance list of ASG.")
        rst = []
        try:
            response = self.dynamodb_client.get_item(
                TableName=f'{self.dynamodb_table_name}',
                Key={
                    'Category': {
                        'S': 'asg_instances',
                    }
                },
                AttributesToGet=[
                    'instance_list'
                ])
            self.logger.info(f"Get item response: {response}")
            items = response.get("Item")
            if items:
                rst = items.get('instance_list').get('L') if items.get('instance_list') else None
        except Exception as err:
            self.logger.error(f"Could not get instance list of ASG: {err}")
        return rst

    def add_asg_instance_dydb(self, instance_id):
        self.logger.info("Add instance ID to Dynamo DB table.")
        cur_list = self.get_asg_instance_list_dydb()
        for instance_dict in cur_list:
            if instance_id in instance_dict.values():
                self.logger.info(f"Instance already in the instance list of DynamoDB: {instance_id}")
                return True
        cur_list.append({
            'S': instance_id
        })
        b_succ= False
        try:
            response = self.dynamodb_client.update_item(
                TableName=f'{self.dynamodb_table_name}',
                Key={
                    'Category': {
                        'S': 'asg_instances',
                    }
                },
                AttributeUpdates={
                    'instance_list': {
                        'Value': {
                            'L': cur_list
                        }
                    }
                })
            self.logger.info(f"Update item response: {response}")
            b_succ = True
        except Exception as err:
            self.logger.error(f"Could not add instance ID to Dynamo DB table: {err}")
        return b_succ

    def remove_asg_instance_dydb(self, instance_id):
        self.logger.info("Remove instance ID to Dynamo DB table.")
        cur_list = self.get_asg_instance_list_dydb()
        for instance_dict in cur_list:
            if instance_id in instance_dict.values():
                cur_list.remove(instance_dict)
        b_succ= False
        try:
            response = self.dynamodb_client.update_item(
                TableName=f'{self.dynamodb_table_name}',
                Key={
                    'Category': {
                        'S': 'asg_instances',
                    }
                },
                AttributeUpdates={
                    'instance_list': {
                        'Value': {
                            'L': cur_list
                        }
                    }
                })
            self.logger.info(f"Update item response: {response}")
            b_succ = True
        except Exception as err:
            self.logger.error(f"Could not remove instance ID to Dynamo DB table: {err}")
        return b_succ

# FortiGate auto-scaling primary ip
    def get_primary(self):
        self.logger.info("Get primary instance infomation.")
        primary_instance_id = None
        primary_ip = None
        try:
            response = self.dynamodb_client.get_item(
                TableName=f'{self.dynamodb_table_name}',
                Key={
                    'Category': {
                        'S': 'primary_instance',
                    }
                },
                AttributesToGet=[
                    'primary_instance_id',
                    'primary_ip'
                ])
            self.logger.info(f"Get item response: {response}")
            items = response.get("Item")
            if items:
                primary_instance_id = items.get('primary_instance_id').get('S') if items.get('primary_instance_id') else None
                primary_ip = items.get('primary_ip').get('S') if items.get('primary_ip') else None
        except Exception as err:
            self.logger.error(f"Could not get primary instance information: {err}")
        return primary_instance_id, primary_ip

    def update_primary(self, instance_id, primary_ip):
        self.logger.info("Update primary instance infomation.")
        b_succ= False
        try:
            response = self.dynamodb_client.update_item(
                TableName=f'{self.dynamodb_table_name}',
                Key={
                    'Category': {
                        'S': 'primary_instance',
                    }
                },
                AttributeUpdates={
                    'primary_instance_id': {
                        'Value': {
                            'S': f'{instance_id}'
                        },
                        'Action': 'PUT'
                    },
                    'primary_ip': {
                        'Value': {
                            'S': f'{primary_ip}'
                        },
                        'Action': 'PUT'
                    }
                })
            self.logger.info(f"Update item response: {response}")
            b_succ = True
        except Exception as err:
            self.logger.error(f"Could not update primary instance information: {err}")
        return b_succ
    
# GWLB target group (target_type ip)
    def gwlb_target_ip(self, instance):
        """Private IP of the interface marked to_gwlb (port2)."""
        intf_setting = json.loads(os.getenv('network_interfaces'))
        gwlb_index = [v["device_index"] for v in intf_setting.values() if v.get("to_gwlb")]
        if not gwlb_index:
            return None
        for intf in instance.get("NetworkInterfaces", []):
            if intf.get("Attachment", {}).get("DeviceIndex") == gwlb_index[0]:
                return intf.get("PrivateIpAddress")
        return None

    def gwlb_deregister_self(self):
        if not self.gwlb_tgp_arn:
            return
        try:
            instance_detail = self.ec2_client.describe_instances(InstanceIds=[self.fgt_vm_id])
            self.gwlb_target("deregister", instance_detail['Reservations'][0]['Instances'][0])
        except Exception as err:
            self.logger.error(f"Could not deregister GWLB target: {err!r}")

    def gwlb_target(self, action, instance):
        if not self.gwlb_tgp_arn:
            return
        ip = self.gwlb_target_ip(instance)
        if not ip:
            self.logger.error(f"Could not find the GWLB data interface IP of {instance.get('InstanceId')}")
            return
        targets = [{"Id": ip}]
        try:
            if action == "register":
                self.elb_client.register_targets(TargetGroupArn=self.gwlb_tgp_arn, Targets=targets)
            else:
                self.elb_client.deregister_targets(TargetGroupArn=self.gwlb_tgp_arn, Targets=targets)
            self.logger.info(f"GWLB target {action}: {ip}")
        except ClientError as err:
            self.logger.error(f"Could not {action} GWLB target {ip}: {err.response['Error']['Code']}")

# FortiGate FGSP (standalone-cluster session sync + standalone-config-sync)
# Every instance owns a slot (DynamoDB item "fgsp_slot_<n>", n = 0..15 = group-member-id).
# Peer lists are rebuilt from the slots, so they follow the number of running instances.
    FGSP_MAX_MEMBERS = 16
    FGSP_SLOT_PREFIX = "fgsp_slot_"
    FGSP_PRIMARY_PRIORITY = 200
    FGSP_SECONDARY_PRIORITY = 100

    @staticmethod
    def _cli_quote(value):
        return '"' + str(value).replace("\\", "\\\\").replace('"', '\\"') + '"'

    def _port_suffix(self):
        return ":" + self.fgt_login_port_number if self.fgt_login_port_number else ""

    def fgsp_mgmt_ip(self, instance):
        """Private IP of the management interface (the one with a public IP, port1)."""
        intf_setting = json.loads(os.getenv('network_interfaces'))
        mgmt_index = [v["device_index"] for v in intf_setting.values() if v.get("enable_public_ip")]
        if not mgmt_index:
            return None
        for intf in instance.get("NetworkInterfaces", []):
            if intf.get("Attachment", {}).get("DeviceIndex") == mgmt_index[0]:
                return intf.get("PrivateIpAddress")
        return None

    def fgsp_sync_info(self, instance):
        """Sync interface info (private ip, subnet gateway, port name, EIP) of an instance dict from describe_instances."""
        for intf in instance.get("NetworkInterfaces", []):
            d_index = intf.get("Attachment", {}).get("DeviceIndex")
            if d_index != self.fgsp_sync_device_index:
                continue
            subnet_id = intf.get("SubnetId")
            gateway = self.fgsp_subnet_gw_cache.get(subnet_id)
            if not gateway:
                subnet = self.ec2_client.describe_subnets(SubnetIds=[subnet_id])["Subnets"][0]
                # AWS reserves the first host address of a subnet for the VPC router
                gateway = str(ipaddress.ip_network(subnet["CidrBlock"]).network_address + 1)
                self.fgsp_subnet_gw_cache[subnet_id] = gateway
            return {
                "instance_id": instance["InstanceId"],
                "ip": intf.get("PrivateIpAddress"),
                # FGSP session sync is L3 and follows the routing table. The HA heartbeat port (port3) has no
                # routes, so session sync leaves via port1 with port1's source IP: peers must use port1's IP.
                "session_ip": self.fgsp_mgmt_ip(instance),
                # Login address of the instance (management port), not of the sync port
                "public_ip": self.get_public_ip(instance),
                "gateway": gateway,
                "port": f"port{d_index + 1}",
            }
        self.logger.error(f"Instance {instance.get('InstanceId')} has no network interface with device_index {self.fgsp_sync_device_index}")
        return None

    def fgsp_describe(self, instance_ids):
        """{instance_id: sync info or None} for instances in pending/running state."""
        rst = {}
        if not instance_ids:
            return rst
        response = self.ec2_client.describe_instances(Filters=[
            {"Name": "instance-id", "Values": list(instance_ids)},
            {"Name": "instance-state-name", "Values": ["pending", "running"]}
        ])
        for reservation in response["Reservations"]:
            for instance in reservation["Instances"]:
                rst[instance["InstanceId"]] = self.fgsp_sync_info(instance)
        return rst

    def fgsp_get_slots(self):
        """{slot: instance_id} stored in DynamoDB."""
        slots = {}
        kwargs = {
            "TableName": self.dynamodb_table_name,
            "FilterExpression": "begins_with(Category, :p)",
            "ExpressionAttributeValues": {":p": {"S": self.FGSP_SLOT_PREFIX}}
        }
        while True:
            response = self.dynamodb_client.scan(**kwargs)
            for item in response.get("Items", []):
                slot = int(item["Category"]["S"][len(self.FGSP_SLOT_PREFIX):])
                slots[slot] = item["instance_id"]["S"]
            if "LastEvaluatedKey" not in response:
                break
            kwargs["ExclusiveStartKey"] = response["LastEvaluatedKey"]
        return slots

    def fgsp_release_slot(self, slot, instance_id):
        try:
            self.dynamodb_client.delete_item(
                TableName=self.dynamodb_table_name,
                Key={"Category": {"S": f"{self.FGSP_SLOT_PREFIX}{slot}"}},
                ConditionExpression="instance_id = :i",
                ExpressionAttributeValues={":i": {"S": instance_id}})
        except ClientError as err:
            if err.response["Error"]["Code"] != "ConditionalCheckFailedException":
                self.logger.error(f"Could not release FGSP slot {slot}: {err}")

    def fgsp_alloc_slot(self, instance_id, ip):
        """Return the group-member-id of this instance. put_item with a condition keeps concurrent Lambdas from sharing a slot."""
        slots = self.fgsp_get_slots()
        for slot, iid in slots.items():
            if iid == instance_id:
                return slot
        # Free slots of instances that are gone (terminated without lifecycle event)
        alive = self.fgsp_describe(set(slots.values()))
        for slot, iid in list(slots.items()):
            if iid not in alive:
                self.logger.info(f"Release stale FGSP slot {slot} of {iid}")
                self.fgsp_release_slot(slot, iid)
                del slots[slot]
        for slot in range(self.FGSP_MAX_MEMBERS):
            if slot in slots:
                continue
            try:
                self.dynamodb_client.put_item(
                    TableName=self.dynamodb_table_name,
                    Item={
                        "Category": {"S": f"{self.FGSP_SLOT_PREFIX}{slot}"},
                        "instance_id": {"S": instance_id},
                        "ip": {"S": ip}
                    },
                    ConditionExpression="attribute_not_exists(Category)")
                return slot
            except ClientError as err:
                if err.response["Error"]["Code"] == "ConditionalCheckFailedException":
                    continue
                raise
        self.logger.error(f"No free FGSP slot, the limit is {self.FGSP_MAX_MEMBERS} members.")
        return None

    def fgsp_members(self, exclude_id=None):
        """Alive FGSP members sorted by slot: [{slot, instance_id, ip, public_ip, gateway, port}]."""
        slots = self.fgsp_get_slots()
        alive = self.fgsp_describe(set(slots.values()) - {exclude_id})
        members = []
        for slot, iid in sorted(slots.items()):
            if iid == exclude_id:
                continue
            if iid not in alive:
                self.logger.info(f"Release stale FGSP slot {slot} of {iid}")
                self.fgsp_release_slot(slot, iid)
                continue
            if alive[iid]:
                members.append(dict(alive[iid], slot=slot))
        return members

    def fgsp_claim_primary(self, old_id, instance_id, ip):
        """Take over the primary record only if it still holds old_id (or is empty)."""
        try:
            self.dynamodb_client.update_item(
                TableName=self.dynamodb_table_name,
                Key={"Category": {"S": "primary_instance"}},
                UpdateExpression="SET primary_instance_id = :id, primary_ip = :ip",
                ConditionExpression="attribute_not_exists(primary_instance_id) OR primary_instance_id = :old",
                ExpressionAttributeValues={
                    ":id": {"S": instance_id},
                    ":ip": {"S": ip},
                    ":old": {"S": old_id or ""}
                })
            return True
        except ClientError as err:
            if err.response["Error"]["Code"] == "ConditionalCheckFailedException":
                return False
            raise

    def fgsp_ensure_primary(self, members, me):
        """Return the instance id of the primary. Elect this instance if the recorded primary is missing or gone."""
        primary_id, _ = self.get_primary()
        alive_ids = {m["instance_id"] for m in members}
        if primary_id and primary_id in alive_ids:
            return primary_id
        if self.fgsp_claim_primary(primary_id, me["instance_id"], me["ip"]):
            self.logger.info(f"{me['instance_id']} is the FGSP config primary.")
            return me["instance_id"]
        primary_id, _ = self.get_primary()
        return primary_id

    def _fgsp_global(self, body):
        """Wrap global-only objects (system ha, vdom-exception, standalone-cluster) for multi-VDOM mode."""
        if os.getenv("fgt_multi_vdom") == "true":
            return "config global\n" + body + "end\n"
        return body

    def _fgsp_ha_peers(self, peers):
        if not peers:
            return ""
        rst = "    config unicast-peers\n"
        for peer in peers:
            rst += f"        edit {peer['slot'] + 1}\n            set peer-ip {peer['ip']}\n        next\n"
        return rst + "    end\n"

    def _fgsp_cluster_peers(self, peers):
        if not peers:
            return ""
        rst = "    config cluster-peer\n"
        for peer in peers:
            rst += (f"        edit {peer['slot'] + 1}\n            set peerip {peer['session_ip'] or peer['ip']}\n"
                    f"            set syncvd root\n            set peervd root\n        next\n")
        return rst + "    end\n"

    def gen_fgsp_config(self):
        """Full FGSP configuration of this instance, with the peers that exist now."""
        me = self.fgsp_sync_info(self.fgt_instance)
        if not me:
            return ""
        slot = self.fgsp_alloc_slot(self.fgt_vm_id, me["ip"])
        if slot is None:
            return ""
        me["slot"] = slot
        members = self.fgsp_members()
        if self.fgt_vm_id not in {m["instance_id"] for m in members}:
            members.append(me)
        primary_id = self.fgsp_ensure_primary(members, me)
        peers = [m for m in members if m["instance_id"] != self.fgt_vm_id]
        priority = self.FGSP_PRIMARY_PRIORITY if primary_id == self.fgt_vm_id else self.FGSP_SECONDARY_PRIORITY
        self.logger.info(f"FGSP: member id {slot}, priority {priority}, peers {[(p['slot'], p['ip']) for p in peers]}")
        port = me["port"]
        body = f"""config system vdom-exception
    edit 1
        set object router.static
    next
    edit 2
        set object system.interface
    next
    edit 3
        set object system.standalone-cluster
    next
end
config system ha
    set group-name {self._cli_quote(self.fgsp_group_name)}
    set password {self._cli_quote(self.fgsp_password)}
    set hbdev {self._cli_quote(port)} 50
    set priority {priority}
    set override enable
    set session-pickup enable
    set session-pickup-connectionless enable
    set session-pickup-nat enable
    set standalone-config-sync enable
    set unicast-status enable
    set unicast-gateway {me['gateway']}
{self._fgsp_ha_peers(peers)}end
config system standalone-cluster
    set standalone-group-id {self.fgsp_group_id}
    set group-member-id {slot}
    set layer2-connection unavailable
    unset session-sync-dev
{self._fgsp_cluster_peers(peers)}end
"""
        return self._fgsp_global(body)

    def fgsp_push(self, member, content):
        """Upload a config script to another member. One login try only, repeated failures lock the admin."""
        public_ip = member.get("public_ip")
        if not public_ip:
            self.logger.info(f"No public IP for {member['instance_id']}, skip.")
            return False
        port = self._port_suffix()
        if not self.connect_to_fgt_http(True, public_ip, max_loop=1, port=port):
            self.logger.error(f"Could not http connect to FortiGate {member['instance_id']}")
            return False
        b_succ = self.upload_config(content, public_ip, port=port)
        if not b_succ:
            self.logger.error(f"Could not update FGSP configuration of {member['instance_id']}")
        return b_succ

    def fgsp_push_peers_to_others(self):
        """Add (idempotent) every other member as peer on each existing member."""
        members = self.fgsp_members()
        for member in members:
            if member["instance_id"] == self.fgt_vm_id:
                continue
            peers = [m for m in members if m["instance_id"] != member["instance_id"]]
            body = (f"config system ha\n{self._fgsp_ha_peers(peers)}end\n"
                    f"config system standalone-cluster\n{self._fgsp_cluster_peers(peers)}end\n")
            self.fgsp_push(member, self._fgsp_global(body))

    def fgsp_leave(self):
        """Terminate event: release the slot, drop this peer on the remaining members, re-elect the primary if needed."""
        slots = self.fgsp_get_slots()
        my_slots = [n for n, iid in slots.items() if iid == self.fgt_vm_id]
        for n in my_slots:
            self.fgsp_release_slot(n, self.fgt_vm_id)
        remaining = self.fgsp_members(exclude_id=self.fgt_vm_id)
        primary_id, _ = self.get_primary()
        if (not primary_id or primary_id == self.fgt_vm_id or primary_id not in {m["instance_id"] for m in remaining}) and remaining:
            new_primary = remaining[0]
            if self.fgsp_claim_primary(primary_id, new_primary["instance_id"], new_primary["ip"]):
                self.logger.info(f"New FGSP config primary: {new_primary['instance_id']}")
                body = f"config system ha\n    set priority {self.FGSP_PRIMARY_PRIORITY}\nend\n"
                self.fgsp_push(new_primary, self._fgsp_global(body))
        elif not remaining:
            self.fgsp_claim_primary(primary_id, "", "")
        for n in my_slots:
            body = (f"config system ha\n    config unicast-peers\n        delete {n + 1}\n    end\nend\n"
                    f"config system standalone-cluster\n    config cluster-peer\n        delete {n + 1}\n    end\nend\n")
            for member in remaining:
                self.fgsp_push(member, self._fgsp_global(body))

    def gen_return_routes(self, fgt_multi_vdom):
        """Static routes for every non-public interface: subnets of the same role in all AZs -> this port's subnet gateway."""
        rst = ""
        for intf_name, intf_conf in self.intf_setting.items():
            if intf_conf.get("enable_public_ip"):
                continue
            subnet_map = intf_conf.get("subnet_id_map", {})
            own_subnet_id = subnet_map.get(self.fgt_az)
            if not own_subnet_id:
                self.logger.error(f"No subnet of {intf_name} in AZ {self.fgt_az}, skip return routes.")
                continue
            try:
                subnets = self.ec2_client.describe_subnets(SubnetIds=list(set(subnet_map.values())))["Subnets"]
            except ClientError as err:
                self.logger.error(f"Could not describe subnets of {intf_name}: {err.response['Error']['Code']}")
                continue
            cidrs = {sn["SubnetId"]: sn["CidrBlock"] for sn in subnets}
            gateway = str(ipaddress.ip_network(cidrs[own_subnet_id]).network_address + 1)
            port = f"port{intf_conf['device_index'] + 1}"
            body = ""
            for subnet_id, cidr in sorted(cidrs.items(), key=lambda x: x[1]):
                if subnet_id == own_subnet_id:
                    continue  # connected route
                body += (f"edit 0\nset dst {cidr}\nset gateway {gateway}\nset device {port}\n"
                         f"set comment {self._cli_quote('return-' + intf_name)}\nnext\n")
            if not body:
                continue
            body = "config router static\n" + body + "end\n"
            if fgt_multi_vdom:
                body = f"config vdom\nedit {intf_conf.get('vdom', 'root')}\n" + body + "end\n"
            self.logger.info(f"Return routes on {port} via {gateway}: {[c for i, c in cidrs.items() if i != own_subnet_id]}")
            rst += body
        return rst

# FortiGate configuration
    def gen_config_content(self):
        gwlb_ips = json.loads(os.getenv('gwlb_ips'))
        user_conf = os.getenv('user_conf')
        fgt_multi_vdom = os.getenv('fgt_multi_vdom') == 'true'
        create_geneve_for_all_az = os.getenv('create_geneve_for_all_az') == 'true'
        self.logger.info(f"gwlb_ips: {gwlb_ips}")
        self.logger.info(f"user_conf: {len(user_conf or '')} characters")
        self.logger.info(f"fgt_multi_vdom: {fgt_multi_vdom}")
        rst = ""
        # Only the port with a public IP (management, port1) installs the DHCP default route.
        # port2 (GENEVE) and port3 (FGSP sync) are attached after boot, so set it here as well as in user-data.
        for intf_name, intf_conf in self.intf_setting.items():
            if intf_conf.get("enable_public_ip"):
                continue
            port = f"port{intf_conf['device_index'] + 1}"
            body = f"config system interface\nedit {port}\nset mode dhcp\nset defaultgw disable\nnext\nend\n"
            if fgt_multi_vdom:
                body = "config global\n" + body + "end\n"
            rst += body
        # Return routes: port2/port3 have no default route, so traffic to the same-role subnets
        # in the other AZs (GWLB ENIs, FGSP peers) must be routed out of that port, not port1.
        rst += self.gen_return_routes(fgt_multi_vdom)
        # Geneve tunnel
        for intf_name, intf_conf in self.intf_setting.items():
            vdom = intf_conf.get("vdom", "root")
            if fgt_multi_vdom:
                rst += f"config vdom\nedit {vdom}\n"
            
            if intf_conf.get("to_gwlb") and gwlb_ips:
                az_list = intf_conf["subnet_id_map"].keys() if create_geneve_for_all_az else [self.fgt_az]
                # Tunnel name is geneve<N>; N is the 1-based position of the AZ in the sorted AZ list,
                # so every instance uses the same name for the same AZ.
                sorted_azs = sorted(intf_conf["subnet_id_map"].keys())
                for az_name in az_list:
                    subnet_id = intf_conf["subnet_id_map"].get(az_name)
                    if not subnet_id:
                        self.logger.error(f"Could not get the Subnet ID of AZ: {az_name}")
                        if fgt_multi_vdom:
                            rst += f"end\n"
                        continue
                    gwlb_ip = gwlb_ips.get(subnet_id)
                    if not gwlb_ip:
                        self.logger.error(f"Could not get the GWLB ip for subnet: {subnet_id}")
                        if fgt_multi_vdom:
                            rst += f"end\n"
                        continue
                    
                    intf_device_index = intf_conf.get("device_index")
                    temp_str = f"""
                    config system geneve
                        edit geneve{sorted_azs.index(az_name) + 1}
                            set interface port{intf_device_index + 1}
                            set type ppp
                            set remote-ip {gwlb_ip}
                        next
                    end
                    config router static
                        edit 0
                            set dst {gwlb_ip}/32
                            set device port{intf_device_index + 1}
                            set dynamic-gateway enable
                        next
                    end
                    """
                    rst += re.sub(r"([\n ])\1*", r"\1", temp_str)

                if fgt_multi_vdom:
                    rst += f"end\n"
        # User configuration
        if user_conf:
            rst += user_conf
        
        # FGSP session sync + standalone-config-sync (must be last, after user_conf)
        if self.enable_fgsp:
            rst += self.gen_fgsp_config()

        return rst

    def upload_config(self, config_content, public_ip=None, port=""):
        self.logger.info("Upload configuration file by HTTP.")
        public_ip = public_ip if public_ip else self.fgt_public_ip
        url = f"https://{public_ip}{port}/api/v2/monitor/system/config-script/upload"
        header = {
            "Content-Type": "application/json",
            "Cookie": self.cookie["cookie"],
            "X-CSRFTOKEN": self.cookie["csrftoken"]
        }
        b64_encode_lic = base64.b64encode(config_content.encode("ascii")).decode("ascii")
        body = {
            "filename": "config_lambda",
            "file_content" : b64_encode_lic
        }
        self.logger.info(f"HTTP request url: {url}.")
        self.logger.info(f"HTTP request body size: {len(body.get('file_content', ''))} bytes (base64).")
        response = requests.post(url, headers=header, json=body, verify=False, timeout=10)
        fgt_return_status = False
        if response.status_code == 200:
            response_json = response.json()
            https_status = 0
            if response_json:
                https_status = response_json['http_status']
                if https_status == 200:
                    fgt_return_status = True
            else:
                self.logger.info("Could not get http return status")
        self.logger.info(f"HTTP request response: {response}, body: {response.text[:300]}")
        response.close()
        return fgt_return_status
        
# using http
    def upload_license_token_http(self, lic_token):
        self.logger.info("Active license token by HTTP.")
        url = f"https://{self.fgt_public_ip}/api/v2/monitor/system/vmlicense/download?&token={lic_token}"
        self.logger.info(f"HTTP request url: {url}.")

        header = {
            "Content-Type": "application/json",
            "Cookie": self.cookie["cookie"],
            "X-CSRFTOKEN": self.cookie["csrftoken"]
        }
        response = requests.post(url, headers=header, verify=False, timeout=10)
        fgt_return_status = False
        if response.status_code == 200:
            response_json = response.json()
            https_status = 0
            if response_json:
                https_status = response_json['http_status']
                if https_status == 200:
                    fgt_return_status = True
            else:
                self.logger.info("Could not get http return status")

        self.logger.info(f"HTTP request response: {response}, body: {response.text[:300]}")
        response.close()
        return fgt_return_status

    def upload_license_file_http(self, lic_file_content):
        self.logger.info("Active license token by HTTP.")
        url = f"https://{self.fgt_public_ip}/api/v2/monitor/system/vmlicense/upload"
        header = {
            "Content-Type": "application/json",
            "Cookie": self.cookie["cookie"],
            "X-CSRFTOKEN": self.cookie["csrftoken"]
        }
        b64_encode_lic = base64.b64encode(lic_file_content.encode("ascii")).decode("ascii")
        body = {
            "file_content" : b64_encode_lic
        }
        self.logger.info(f"HTTP request url: {url}.")
        self.logger.info(f"HTTP request body size: {len(body.get('file_content', ''))} bytes (base64).")
        response = requests.post(url, headers=header, json=body, verify=False, timeout=10)
        fgt_return_status = False
        if response.status_code == 200:
            response_json = response.json()
            https_status = 0
            if response_json:
                https_status = response_json['http_status']
                if https_status == 200:
                    fgt_return_status = True
            else:
                self.logger.info("Could not get http return status")
        self.logger.info(f"HTTP request response: {response}, body: {response.text[:300]}")
        response.close()
        return fgt_return_status

    def _store_session_cookies(self, jar):
        """Keep the session cookie (APSCOOKIE_*) and CSRF token (ccsrftoken*) of a login."""
        session_cookie = None
        csrf_cookie = None
        # FortiOS <= 7.4: APSCOOKIE_* / ccsrftoken*; FortiOS 7.6.x: session_key_<port>_* / ccsrf_token_<port>_*
        for c in jar:
            if c.name.startswith(("APSCOOKIE", "session_key")):
                session_cookie = c
            elif c.name.startswith(("ccsrftoken", "ccsrf_token")):
                csrf_cookie = c
        if session_cookie is None or csrf_cookie is None:
            return False
        self.cookie["cookie"] = "; ".join(f"{c.name}={c.value}" for c in jar)
        self.cookie["csrftoken"] = csrf_cookie.value.strip('"')
        return True

    def _login_with_password(self, public_ip, port, fgt_password):
        """Log in as admin with fgt_password. Returns True when session cookies were obtained.

        1. POST /api/v2/authentication (JSON). If FortiOS rejects the password, stop here so that a
           wrong password costs one failed attempt only (admin lockout is 3 failures by default).
        2. If the password was accepted but no session cookies came back, POST /logincheck as a form.
        """
        base = f"https://{public_ip}{port}"
        session = requests.Session()
        # FortiOS 7.6.x expects "password" plus GUI-like Origin/Referer headers; older builds use "secretkey"
        session.headers.update({"Origin": base, "Referer": f"{base}/login"})
        response = session.post(
            f"{base}/api/v2/authentication",
            json={
                "username": "admin",
                "password": fgt_password,
                "secretkey": fgt_password,
                "ack_pre_disclaimer": True,
                "ack_post_disclaimer": True,
                "request_key": True
            },
            verify=False, timeout=10
        )
        try:
            response_json = response.json() or {}
        except ValueError:
            response_json = {}
        status = response_json.get("status_code", response_json.get("status"))
        self.logger.info(
            f"Password login (/api/v2/authentication): http={response.status_code}, status={status}, "
            f"status_message={response_json.get('status_message')}, error={response_json.get('error')}, "
            f"error_message={response_json.get('error_message')}, cookies={[c.name for c in session.cookies]}"
        )
        response.close()
        if response_json.get("status_message") == "LOGIN_FAILED":
            return False
        if self._store_session_cookies(session.cookies):
            return True

        response = session.post(
            f"{base}/logincheck",
            data={"username": "admin", "secretkey": fgt_password, "ajax": "1"},
            verify=False, timeout=10
        )
        self.logger.info(
            f"Password login (/logincheck): http={response.status_code}, cookies={[c.name for c in session.cookies]}"
        )
        response.close()
        return self._store_session_cookies(session.cookies)

    def connect_to_fgt_http(self, check_get=False, public_ip=None, max_loop=10, port=""):
        self.logger.info("Check connection to FortiGate instance.")
        login_succ = False
        public_ip = public_ip if public_ip else self.fgt_public_ip
        fgt_password = os.getenv("fgt_password")
        self.logger.info(f"fgtip: {public_ip}")

        for i in range(max_loop):
            if i > 0:
                self.logger.info(f"Sleep {i} 30 sec.")
                time.sleep(30)
            try:
                login_succ = self._login_with_password(public_ip, port, fgt_password)
                if login_succ and check_get:
                    login_succ = self.check_get_http(public_ip, port)
            except Exception as e:
                login_succ = False
                self.logger.info(f"Could not log in to FortiGate {public_ip}, try again: {e!r}")
            if login_succ:
                break

        return login_succ

    def change_password(self):
        """Make sure admin uses fgt_password.

        The user-data already sets fgt_password at boot, so a fgt_password login is tried first.
        Only if that fails, the initial password (instance ID) is used to set fgt_password.
        At most one failed login per attempt, which keeps clear of the admin lockout.
        FortiOS returns "status_code" (older builds) or "status" (e.g. 7.6.x); both are accepted.
        """
        self.logger.info("Change password for FortiGate instance.")
        b_succ = False
        fgt_password = os.getenv("fgt_password")
        self.logger.info(f"fgtip: {self.fgt_public_ip}")
        session_key = ""
        max_loop = 15
        url = f"https://{self.fgt_public_ip}/api/v2/authentication"
        header = {
            "Content-Type": "application/json",
            "Origin": f"https://{self.fgt_public_ip}",
            "Referer": f"https://{self.fgt_public_ip}/login"
        }
        for i in range(max_loop):
            self.logger.info(f"Password check attempt {i + 1}/{max_loop}.")
            try:
                if self._login_with_password(self.fgt_public_ip, "", fgt_password):
                    self.logger.info("Login with fgt_password succeeded, password is already set.")
                    b_succ = True
                    break
                body = {
                    "username" : "admin",
                    "password" : f"{self.fgt_vm_id}",
                    "secretkey" : f"{self.fgt_vm_id}",
                    "ack_pre_disclaimer" : True,
                    "ack_post_disclaimer" : True,
                    "new_password1" : f"{fgt_password}",
                    "new_password2" : f"{fgt_password}",
                    "request_key": True
                }
                response = requests.post(url, headers=header, json=body, verify=False, timeout=10)
                try:
                    response_json = response.json() or {}
                except ValueError:
                    response_json = {}
                status = response_json.get("status_code", response_json.get("status"))
                self.logger.info(
                    f"Instance-ID login: http={response.status_code}, status={status}, "
                    f"status_message={response_json.get('status_message')}, "
                    f"error={response_json.get('error')}, error_message={response_json.get('error_message')}"
                )
                response.close()
                if response.status_code == 200 and status == 5:
                    b_succ = True
                    session_key = response_json.get("session_key", "")
                    break
            except Exception as e:
                self.logger.info(f"Could not reach FortiGate, try again: {e!r}")
            self.logger.info(f"Sleep {i} 30 sec.")
            time.sleep(30)
        if b_succ and session_key:
            # Logout
            try:
                response = requests.post(url, headers=header, json={"session_key": f"{session_key}"}, verify=False, timeout=10)
                response.close()
            except Exception as e:
                self.logger.info(f"Logout exception: {e!r}")

        return b_succ

    def check_get_http(self, public_ip=None, port=""):
        self.logger.info("Check get system status.")
        public_ip = public_ip if public_ip else self.fgt_public_ip
        url = f"https://{public_ip}{port}/api/v2/monitor/system/status"
        header = {
            "Content-Type": "application/json",
            "Cookie": self.cookie["cookie"],
            "X-CSRFTOKEN": self.cookie["csrftoken"]
        }
        self.logger.info(f"HTTP request url: {url}.")
        fgt_return_status = False
        try:
            response = requests.get(url, headers=header, verify=False, timeout=30)
            if response.status_code == 200:
                response_json = response.json()
                if response_json:
                    status = response_json['status']
                    if status == "success":
                        fgt_return_status = True
                else:
                    self.logger.info("Could not get http return status")
            self.logger.info(f"HTTP request response: {response}.")
            response.close()
        except:
            self.logger.info("Could not get http return status, try again.")
        return fgt_return_status

 
def lambda_handler(event, context):
    ## Setup logger
    logger = logging.getLogger("lambda")
    logger.setLevel(logging.INFO)

    fgtObject = FgtConf(event)
    ## Terminate: take the data port out of the GWLB target group before its ENI is deleted
    if event.get("detail-type") == "EC2 Instance-terminate Lifecycle Action":
        fgtObject.gwlb_deregister_self()

    ## Network Interface operations
    intfObject = NetworkInterface()
    intfObject.main(event)

    ## FortiGate configuration operations
    fgtObject.main()

    return {}