import json
from unittest.mock import patch

from django.test import SimpleTestCase, override_settings
from tencentcloud.common.exception.tencent_cloud_sdk_exception import TencentCloudSDKException

from . import account_email


@override_settings(
    MOBILE_EMAIL_ENABLED=True, TENCENT_SES_SECRET_ID='test-id', TENCENT_SES_SECRET_KEY='test-key',
    TENCENT_SES_REGION='ap-guangzhou', TENCENT_SES_TEMPLATE_ID='123',
    DEFAULT_FROM_EMAIL='书隅 <account@notify.example.org>', LIBRARY_SUPPORT_EMAIL='support@example.org',
)
class TencentAccountEmailTests(SimpleTestCase):
    @patch('catalog.account_email.SesClient.call')
    def test_sends_transactional_template_with_leading_zero_and_diagnostic_ids(self, call):
        call.return_value = json.dumps({'Response': {'MessageId': 'message-123', 'RequestId': 'request-123'}})
        with self.assertLogs('catalog.account_email', level='INFO') as logs:
            result = account_email.send_login_code('person@example.org', '000042')
        self.assertEqual(result, 'message-123')
        action, data = call.call_args.args
        self.assertEqual(action, 'SendEmail')
        self.assertEqual(data['FromEmailAddress'], '书隅 <account@notify.example.org>')
        self.assertEqual(data['Subject'], '书隅账号验证码')
        self.assertEqual(data['Destination'], ['person@example.org'])
        self.assertEqual(data['Template']['TemplateID'], 123)
        self.assertEqual(json.loads(data['Template']['TemplateData']), {'code': '000042'})
        self.assertEqual(data['TriggerType'], 1)
        self.assertEqual(data['Unsubscribe'], '0')
        self.assertEqual(data['ReplyToAddresses'], 'support@example.org')
        self.assertNotIn('Simple', data)
        self.assertIn('message-123', logs.output[0])
        self.assertIn('request-123', logs.output[0])
        for value in ('000042', 'test-key', 'person@example.org'):
            self.assertNotIn(value, '\n'.join(logs.output))

    @patch('catalog.account_email.SesClient.call')
    def test_missing_configuration_and_disabled_switch_never_call_provider(self, call):
        for name, value in (
            ('MOBILE_EMAIL_ENABLED', False), ('TENCENT_SES_SECRET_ID', ''),
            ('TENCENT_SES_SECRET_KEY', ''), ('TENCENT_SES_REGION', ''),
            ('DEFAULT_FROM_EMAIL', ''), ('TENCENT_SES_TEMPLATE_ID', ''),
            ('TENCENT_SES_TEMPLATE_ID', 'not-an-id'), ('TENCENT_SES_TEMPLATE_ID', '0'),
            ('TENCENT_SES_TEMPLATE_ID', '-1'),
        ):
            with self.subTest(setting=name, value=value), override_settings(**{name: value}):
                self.assertFalse(account_email.enabled())
                with self.assertRaises(account_email.EmailUnavailable):
                    account_email.send_login_code('person@example.org', '000042')
        call.assert_not_called()

    @patch('catalog.account_email.SesClient.call')
    def test_provider_rejection_and_network_errors_have_safe_diagnostics(self, call):
        for error, expected in (
            (TencentCloudSDKException('FailedOperation.InvalidTemplateID',
                                     'private: test-key 000042 person@example.org', 'request-456'),
             'FailedOperation.InvalidTemplateID'),
            (TimeoutError('private: test-key 000042 person@example.org'), 'TimeoutError'),
        ):
            with self.subTest(error=expected):
                call.side_effect = error
                with self.assertLogs('catalog.account_email', level='WARNING') as logs:
                    with self.assertRaises(account_email.EmailUnavailable):
                        account_email.send_login_code('person@example.org', '000042')
                output = '\n'.join(logs.output)
                self.assertIn(expected, output)
                for value in ('000042', 'test-key', 'person@example.org'):
                    self.assertNotIn(value, output)

    @patch('catalog.account_email.SesClient.call')
    def test_missing_message_id_is_not_reported_as_success(self, call):
        call.return_value = json.dumps({'Response': {'RequestId': 'request-789'}})
        with self.assertLogs('catalog.account_email', level='WARNING') as logs:
            with self.assertRaises(account_email.EmailUnavailable):
                account_email.send_login_code('person@example.org', '000042')
        self.assertIn('request-789', logs.output[0])
