# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

import time
import hmac
import hashlib
import base64
import requests
import uuid

class SwitchbotLibrary:
    def __init__(self, token, secret):
        self.token = token
        self.secret = secret
        self.base_url = 'https://api.switch-bot.com/v1.1/devices'
        self.device_id = ''
        self.retry_time = 0.0

    def generate_signature(self):
        nonce = str(uuid.uuid4())
        timestamp = int(round(time.time() * 1000))
        message = f'{self.token}{timestamp}{nonce}'.encode('utf-8')
        secret_enc = self.secret.encode('utf-8')
        signature = base64.b64encode(hmac.new(secret_enc, msg=message, digestmod=hashlib.sha256).digest()).decode('utf-8')
        return signature, timestamp, nonce

    def _get_headers(self):
        signature, timestamp, nonce = self.generate_signature()
        return {
            'Authorization': self.token,
            'sign': signature,
            'nonce': nonce,
            't': str(timestamp),
            'Content-Type': 'application/json',
        }

    def _check_response(self, response, action):
        data = response.json()
        if not response.ok or data.get('statusCode') != 100:
            raise RuntimeError(
                f'SwitchBot {action} failed: HTTP {response.status_code}, '
                f'API status {data.get("statusCode", "missing")}: {data.get("message", "No error message")}'
            )
        return data

    def get_devices(self):
        deadline = time.monotonic() + 30
        last_error = 'No response received.'
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            attempt_start = time.monotonic()
            try:
                response = requests.get(
                    self.base_url, headers=self._get_headers(), timeout=min(10, remaining)
                )
                return self._check_response(response, 'device lookup')
            except requests.RequestException as error:
                last_error = f'SwitchBot device lookup failed: {type(error).__name__}.'
            except RuntimeError as error:
                last_error = str(error)
            remaining = deadline - time.monotonic()
            if remaining > 0:
                print(f'{last_error} Retrying device lookup in {min(5, remaining):g} seconds.')
                time.sleep(min(5, remaining))
            self.retry_time += time.monotonic() - attempt_start
        raise RuntimeError(f'SwitchBot device lookup did not succeed within 30 seconds. {last_error}')

    def get_switchbot_retry_time(self):
        return self.retry_time

    def get_device_id(self, device_name):
        devices_data = self.get_devices()
        if 'body' in devices_data and 'deviceList' in devices_data['body']:
            for device in devices_data['body']['deviceList']:
                if device['deviceName'] == device_name:
                    return device['deviceId']
        raise RuntimeError(f'SwitchBot device "{device_name}" was not found in the device list.')

    def send_command(self, command):
        url = f'{self.base_url}/{self.device_id}/commands'
        response = requests.post(url, headers=self._get_headers(), json=command, timeout=10)
        self._check_response(response, f'command "{command["command"]}" for device {self.device_id}')

    def press_button(self, device_name):
        self.device_id = self.get_device_id(device_name)
        command = {
            "command": "press",
            "parameter": "default",
            "commandType": "command"
        }
        return self.send_command(command)
