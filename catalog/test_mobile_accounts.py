import json
from datetime import timedelta
from unittest.mock import patch

from django.contrib.auth import get_user_model
from django.contrib.auth.hashers import check_password
from django.test import TestCase, override_settings
from django.utils import timezone
from tencentcloud.common.exception.tencent_cloud_sdk_exception import TencentCloudSDKException
from tencentcloud.ses.v20201002.models import SendEmailResponse

from .models import AuthRateWindow, Copy, Edition, EmailLoginChallenge, LoginIdentity, MobileToken


@override_settings(
    MOBILE_EMAIL_ENABLED=True, TENCENT_SES_SECRET_ID='test-id', TENCENT_SES_SECRET_KEY='test-key',
    TENCENT_SES_REGION='ap-guangzhou', TENCENT_SES_TEMPLATE_ID='123',
    DEFAULT_FROM_EMAIL='书隅 <account@notify.example.org>',
)
class MobileAccountTests(TestCase):
    def setUp(self):
        response = SendEmailResponse()
        response.MessageId, response.RequestId = 'test-message', 'test-request'
        sender = patch('catalog.account_email.SesClient.SendEmail', return_value=response)
        self.send_email = sender.start()
        self.addCleanup(sender.stop)

    def post(self, endpoint, data=None, auth=None):
        return self.client.post('/api/mobile/' + endpoint + '/', data or {}, content_type='application/json',
                                **(auth or {}))

    def password_session(self, name='existing'):
        user = get_user_model().objects.create_user(username=name, password='test-only-password')
        response = self.post('login', {'username': name, 'password': 'test-only-password'})
        return user, self.auth(response)

    def auth(self, response):
        self.assertEqual(response.status_code, 200, response.content)
        return {'HTTP_AUTHORIZATION': 'Bearer ' + response.json()['token']}

    def send_code(self, email, purpose='login'):
        response = self.post('account/email/send', {'email': email, 'purpose': purpose})
        self.assertEqual(response.status_code, 200, response.content)
        return json.loads(self.send_email.call_args.args[0].Template.TemplateData)['code']

    def legacy_code(self, email):
        response = self.post('account/email/send', {'email': email})
        self.assertEqual(response.status_code, 200)
        return json.loads(self.send_email.call_args.args[0].Template.TemplateData)['code']

    def test_legacy_signup_creates_once_without_password_then_build2_can_set_one(self):
        email = 'legacy@example.invalid'
        proof = {'email': email, 'code': self.legacy_code(' Legacy@Example.Invalid ')}
        login = self.post('account/email/login', proof)
        session = self.auth(login)
        self.assertEqual(login.json()['copy_count'], 0)
        self.assertEqual(self.post('account/email/login', proof).status_code, 400)
        identity = LoginIdentity.objects.get()
        self.assertEqual(identity.subject, email)
        self.assertFalse(identity.password_hash)
        self.assertFalse(identity.user.has_usable_password())
        fields = {'email': email, 'password': 'fixture-only-book-shelf'}
        self.assertEqual(self.post('account/email/password', fields).status_code, 401)
        self.auth(self.post('account/email/reset', {
            **fields, 'code': self.fresh_code(email, 'reset'), 'expected_username': identity.user.username,
        }))
        self.assertEqual(self.client.get('/api/mobile/me/', **session).status_code, 401)
        self.auth(self.post('account/email/password', fields))
        self.assertEqual(get_user_model().objects.get().pk, identity.user_id)

    def test_legacy_reauthentication_and_extra_fields_never_create(self):
        for i, extra in enumerate(({'expected_username': 'other'}, {'expected_username': None},
                                   {'expected_username': ''}, {'password': 'fixture'}, {'purpose': 'login'})):
            with self.subTest(case=i):
                email = f'reauth{i}@example.invalid'
                result = self.post('account/email/login', {
                    'email': email, 'code': self.legacy_code(email), **extra,
                })
                self.assertIn(result.status_code, (400, 401))
        self.assertFalse(get_user_model().objects.exists())

    def test_build2_login_cannot_downgrade_at_redemption_or_request_internal_purpose(self):
        email = 'explicit@example.invalid'
        for purpose in ('legacy-signup', None, '', False):
            self.assertEqual(self.post('account/email/send', {'email': email, 'purpose': purpose}).status_code, 400)
        code = self.send_code(email, 'login')
        self.assertEqual(self.post('account/email/login', {'email': email, 'code': code}).status_code, 409)
        self.assertFalse(get_user_model().objects.exists())
        self.assertFalse(LoginIdentity.objects.exists())

    def test_legacy_cannot_set_password_or_spend_registration_or_reset_codes(self):
        email = 'scopes@example.invalid'
        fields = {'email': email, 'password': 'fixture-only-book-shelf'}
        code = self.legacy_code(email)
        for action in ('register', 'reset'):
            self.assertEqual(self.post('account/email/' + action, {**fields, 'code': code}).status_code, 400)
        self.assertFalse(get_user_model().objects.exists())
        for purpose in ('reset', 'register'):
            code = self.fresh_code(email, purpose)
            self.assertEqual(self.post('account/email/login', {'email': email, 'code': code}).status_code, 400)
            self.assertFalse(get_user_model().objects.exists())
        self.auth(self.post('account/email/register', {**fields, 'code': code}))
        identity = LoginIdentity.objects.get()
        self.assertTrue(check_password(fields['password'], identity.password_hash))
        self.assertFalse(identity.user.has_usable_password())

    def test_bound_legacy_and_build2_logins_preserve_password_and_library(self):
        email = 'bound@example.invalid'
        fields = {'email': email, 'password': 'fixture-only-book-shelf'}
        self.auth(self.post('account/email/register', {**fields, 'code': self.send_code(email, 'register')}))
        identity = LoginIdentity.objects.get()
        item = Copy.objects.create(edition=Edition.objects.create(owner=identity.user, title='Fixture'))
        for legacy in (True, False):
            EmailLoginChallenge.objects.update(sent_at=timezone.now() - timedelta(seconds=61))
            code = self.legacy_code(email) if legacy else self.send_code(email, 'login')
            session = self.auth(self.post('account/email/login', {'email': email, 'code': code}))
            snapshot = self.client.get('/api/mobile/snapshot/', **session).json()
            self.assertEqual(snapshot['items'][0]['copy']['id'], item.pk)
            self.assertEqual(LoginIdentity.objects.get().password_hash, identity.password_hash)
        self.auth(self.post('account/email/password', fields))
        self.assertEqual(get_user_model().objects.count(), 1)

    def test_legacy_bind_uses_existing_owner_and_does_not_register(self):
        user, auth = self.password_session()
        email = 'bind@example.invalid'
        response = self.post('account/email/bind', {'email': email, 'code': self.legacy_code(email)}, auth)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(LoginIdentity.objects.get().user_id, user.pk)
        self.assertEqual(get_user_model().objects.count(), 1)

    def test_legacy_binding_state_change_does_not_create_or_take_over(self):
        email = 'race@example.invalid'
        code = self.legacy_code(email)
        user = get_user_model().objects.create_user(username='fixture')
        identity = LoginIdentity.objects.create(user=user, provider='email', subject=email)
        self.assertEqual(self.post('account/email/login', {'email': email, 'code': code}).status_code, 409)
        self.assertEqual(get_user_model().objects.count(), 1)
        self.assertFalse(MobileToken.objects.exists())
        EmailLoginChallenge.objects.update(sent_at=timezone.now() - timedelta(seconds=61))
        code = self.legacy_code(email)
        identity.delete()
        self.assertEqual(self.post('account/email/login', {'email': email, 'code': code}).status_code, 409)
        self.assertFalse(LoginIdentity.objects.exists())
        self.assertEqual(get_user_model().objects.count(), 1)

    def test_legacy_expiry_attempt_count_and_resend_limit(self):
        email = 'attempts@example.invalid'
        code = self.legacy_code(email)
        self.assertEqual(self.post('account/email/send', {'email': email, 'purpose': 'login'}).status_code, 429)
        wrong = str((int(code) + 1) % 1_000_000).zfill(6)
        for count in range(1, 6):
            self.assertEqual(self.post('account/email/login', {'email': email, 'code': wrong}).status_code, 400)
            self.assertEqual(EmailLoginChallenge.objects.get().attempts, count)
        self.assertEqual(self.post('account/email/login', {'email': email, 'code': code}).status_code, 400)
        EmailLoginChallenge.objects.update(sent_at=timezone.now() - timedelta(seconds=61))
        code = self.legacy_code(email)
        EmailLoginChallenge.objects.update(sent_at=timezone.now() - timedelta(minutes=11))
        self.assertEqual(self.post('account/email/login', {'email': email, 'code': code}).status_code, 400)
        self.assertFalse(get_user_model().objects.exists())

    def test_email_binding_and_restore_keep_existing_book_ids(self):
        user, auth = self.password_session()
        edition = Edition.objects.create(owner=user, title='Existing')
        copy = Copy.objects.create(edition=edition)
        email = 'Person@example.org'
        code = self.send_code(email)
        self.assertEqual(self.post('account/email/bind', {'email': email, 'code': code}, auth).status_code, 200)
        self.assertEqual(self.post('account/email/login', {'email': email, 'code': code}).status_code, 400)
        MobileToken.objects.all().delete()
        EmailLoginChallenge.objects.update(sent_at=timezone.now() - timedelta(seconds=61))
        code = self.send_code(email)
        login = self.post('account/email/login', {'email': email, 'code': code})
        auth = self.auth(login)
        self.assertEqual(login.json()['copy_count'], 1)
        snapshot = self.client.get('/api/mobile/snapshot/', **auth).json()
        self.assertEqual(snapshot['items'][0]['copy']['id'], copy.pk)
        self.assertEqual(get_user_model().objects.count(), 1)

    def test_email_registration_requires_code_and_reauth_cannot_create_other_account(self):
        email = 'new@example.org'
        code = self.send_code(email)
        self.assertEqual(self.post('account/email/send', {'email': email}).status_code, 429)
        wrong = '000000' if code != '000000' else '000001'
        self.assertEqual(self.post('account/email/login', {'email': email, 'code': wrong}).status_code, 400)
        self.assertEqual(self.post('account/email/login', {
            'email': email, 'code': code, 'expected_username': 'someone-else',
        }).status_code, 401)
        self.assertEqual(get_user_model().objects.count(), 0)
        EmailLoginChallenge.objects.update(sent_at=timezone.now() - timedelta(seconds=61))
        self.assertEqual(self.post('account/email/login', {
            'email': email, 'code': self.send_code(email),
        }).status_code, 409)
        self.assertFalse(get_user_model().objects.exists())
        EmailLoginChallenge.objects.update(sent_at=timezone.now() - timedelta(seconds=61))
        signup = self.post('account/email/register', {
            'email': email, 'code': self.send_code(email, 'register'), 'password': 'guest-book-test',
        })
        auth = self.auth(signup)
        self.assertEqual(signup.json()['copy_count'], 0)
        self.assertEqual(self.client.get('/api/mobile/snapshot/', **auth).json()['items'], [])
        self.assertFalse(get_user_model().objects.get().has_usable_password())

    def fresh_code(self, email, purpose):
        EmailLoginChallenge.objects.update(sent_at=timezone.now() - timedelta(seconds=61))
        return self.send_code(email, purpose)

    def test_registration_validates_password_and_does_not_replace_existing_account(self):
        email = 'reader@example.org'
        code = self.send_code(email, 'register')
        data = {'email': ' Reader@Example.org ', 'code': code}
        for bad in (None, [], 'short', ' ' * 12, '123456789012', 'password', 'reader@example.org', 'x' * 129):
            with self.subTest(bad=bad):
                self.assertEqual(self.post('account/email/register', {**data, 'password': bad}).status_code, 400)
        self.assertFalse(get_user_model().objects.exists())
        password = '  测试书架-test!  '
        data['password'] = password
        auth = self.auth(self.post('account/email/register', data))
        identity = LoginIdentity.objects.get(subject=email)
        self.assertNotEqual(identity.password_hash, password)
        self.assertTrue(check_password(password, identity.password_hash))
        self.assertTrue(self.client.get('/api/mobile/account/identities/', **auth).json()['has_email_password'])
        self.assertEqual(self.post('account/email/register', data).status_code, 400)
        data.update(code=self.fresh_code(email, 'register'), password='replacement-test')
        self.assertEqual(self.post('account/email/register', data).status_code, 409)
        self.assertEqual(get_user_model().objects.count(), 1)
        self.assertEqual(self.post('account/email/password', {
            'email': email, 'password': password.strip(),
        }).status_code, 401)
        with self.settings(MOBILE_EMAIL_ENABLED=False):
            caps = self.client.get('/api/mobile/account/capabilities/').json()
            self.assertTrue(caps['email_password'])
            self.assertFalse(caps['email'])
            self.auth(self.post('account/email/password', {'email': data['email'], 'password': password}))
            self.assertEqual(self.post('account/email/reset', data).status_code, 503)

    def test_setup_reset_and_login_preserve_library_web_password_and_apple(self):
        user, old = self.password_session()
        copy = Copy.objects.create(edition=Edition.objects.create(owner=user, title='Keep'))
        email = 'bound@example.org'
        LoginIdentity.objects.create(user=user, provider='email', subject=email)
        apple = LoginIdentity.objects.create(user=user, provider='apple', subject='apple-subject')
        path = 'account/email/password'
        data = {'email': email, 'password': 'test-only-password'}
        self.assertEqual(self.post(path, data).status_code, 401)
        data['password'] = 'first-mobile-test'
        code = self.send_code(email, 'reset')
        self.assertEqual(self.post('account/email/login', {'email': email, 'code': code}).status_code, 400)
        self.assertEqual(self.post('account/email/register', {**data, 'code': code}).status_code, 400)
        first = self.auth(self.post('account/email/reset', {**data, 'code': code, 'expected_username': user.username}))
        self.assertEqual(self.client.get('/api/mobile/me/', **old).status_code, 401)
        self.assertEqual(self.post('account/email/reset', {**data, 'code': code}).status_code, 400)
        self.assertEqual(self.post(path, {**data, 'expected_username': 'other'}).status_code, 401)
        second = self.auth(self.post(path, data))
        verified = self.auth(self.post('account/email/login', {
            'email': email, 'code': self.fresh_code(email, 'login'),
        }))
        new = {**data, 'password': 'second-mobile-test'}
        reset = self.auth(self.post('account/email/reset', {**new, 'code': self.fresh_code(email, 'reset')}))
        for auth in (first, second, verified):
            self.assertEqual(self.client.get('/api/mobile/me/', **auth).status_code, 401)
        self.assertEqual(self.post(path, data).status_code, 401)
        self.auth(self.post(path, new))
        snapshot = self.client.get('/api/mobile/snapshot/', **reset).json()
        self.assertEqual(snapshot['items'][0]['copy']['id'], copy.pk)
        user.refresh_from_db()
        self.assertTrue(user.check_password('test-only-password'))
        self.assertTrue(LoginIdentity.objects.filter(pk=apple.pk, user=user).exists())
        self.assertEqual(self.unbind('email', reset).status_code, 200)
        self.assertEqual(self.post(path, new).status_code, 401)

    def test_reset_cannot_register_rebind_or_target_another_library(self):
        email = 'reader@example.org'
        data = {'email': email, 'password': 'test-new-password'}
        reset = 'account/email/reset'
        self.assertEqual(self.post(reset, {**data, 'code': self.send_code(email, 'reset')}).status_code, 401)
        self.assertFalse(get_user_model().objects.exists())
        user, auth = self.password_session()
        identity = LoginIdentity.objects.create(user=user, provider='email', subject=email)
        code = self.fresh_code(email, 'login')
        self.assertEqual(self.post(reset, {**data, 'code': code}).status_code, 400)
        code = self.fresh_code(email, 'reset')
        self.assertEqual(self.post(reset, {**data, 'code': code, 'expected_username': 'other'}).status_code, 401)
        identity.refresh_from_db()
        self.assertFalse(identity.password_hash)
        self.assertEqual(self.client.get('/api/mobile/me/', **auth).status_code, 200)
        code = self.fresh_code(email, 'reset')
        identity.delete()
        LoginIdentity.objects.create(user=user, provider='email', subject=email)
        self.assertEqual(self.post(reset, {**data, 'code': code}).status_code, 400)
        user.is_active = False
        user.save()
        self.assertEqual(self.post(reset, {**data, 'code': self.fresh_code(email, 'reset')}).status_code, 401)
        self.assertFalse(LoginIdentity.objects.get().password_hash)

    def test_web_profile_email_is_not_proof_of_ownership(self):
        email = 'profile@example.org'
        user, auth = self.password_session()
        user.email = email
        user.save()
        data = {'email': email, 'password': 'test-only-password'}
        self.assertEqual(self.post('account/email/password', data).status_code, 401)
        self.assertEqual(self.post('account/email/reset', {
            **data, 'code': self.send_code(email, 'reset'),
        }).status_code, 401)
        self.assertFalse(LoginIdentity.objects.exists())
        self.assertEqual(self.client.get('/api/mobile/me/', **auth).status_code, 200)

    def test_password_cannot_follow_a_replacement_email_or_access_disabled_user(self):
        email = 'first@example.org'
        data = {'email': email, 'password': 'sample-reader-password'}
        auth = self.auth(self.post('account/email/register', {
            **data, 'code': self.send_code(email, 'register'),
        }))
        replacement = 'second@example.org'
        self.assertEqual(self.post('account/email/bind', {
            'email': replacement, 'code': self.send_code(replacement),
        }, auth).status_code, 409)
        self.assertEqual(LoginIdentity.objects.get().subject, email)
        self.assertEqual(self.unbind('email', auth).status_code, 409)
        get_user_model().objects.update(is_active=False)
        disabled = self.post('account/email/password', data)
        self.assertEqual(disabled.status_code, 401)
        self.assertEqual(disabled.content, self.post('account/email/password', {
            **data, 'email': replacement,
        }).content)
        self.assertEqual(MobileToken.objects.count(), 1)

    def test_reset_challenge_expires_and_locks_after_five_guesses(self):
        email = 'forgot@example.org'
        code = self.send_code(email, 'reset')
        data = {'email': email, 'password': 'test-forgot-password', 'code': code}
        url = 'account/email/reset'
        wrong = str((int(code) + 1) % 1_000_000).zfill(6)
        for _ in range(5):
            self.assertEqual(self.post(url, {**data, 'code': wrong}).status_code, 400)
        self.assertEqual(self.post(url, data).status_code, 400)
        data['code'] = self.fresh_code(email, 'reset')
        EmailLoginChallenge.objects.update(sent_at=timezone.now() - timedelta(minutes=10))
        self.assertEqual(self.post(url, data).status_code, 400)

    def test_password_limits_by_normalized_email_and_ip_and_generic_errors(self):
        user, _ = self.password_session()
        email = 'bound@example.org'
        LoginIdentity.objects.create(user=user, provider='email', subject=email)

        def attempt(address):
            return self.post('account/email/password', {'email': address, 'password': 'wrong'})

        unknown = attempt('unknown@example.org')
        unset = attempt(email)
        self.assertEqual(unknown.status_code, 401)
        self.assertEqual(unknown.content, unset.content)
        with patch('catalog.mobile_accounts.verify_password', return_value=(False, False)) as verify:
            for _ in range(9):
                self.assertEqual(attempt(email.upper()).status_code, 401)
            self.assertEqual(attempt(email).status_code, 429)
            self.assertEqual(verify.call_count, 9)
            for index in range(48):
                self.assertEqual(attempt(f'test{index}@example.org').status_code, 401)
            self.assertEqual(attempt('another@example.org').status_code, 429)
            AuthRateWindow.objects.update(started_at=timezone.now() - timedelta(hours=1))
            self.assertEqual(attempt(email).status_code, 401)

    @override_settings(TENCENT_SES_TEMPLATE_ID='')
    def test_incomplete_email_setup_hides_capability_and_rejects_send(self):
        self.assertFalse(self.client.get('/api/mobile/account/capabilities/').json()['email'])
        self.assertEqual(self.post('account/email/send', {'email': 'person@example.org'}).status_code, 503)
        self.send_email.assert_not_called()
        self.assertFalse(EmailLoginChallenge.objects.exists())

    def test_provider_failure_invalidates_code_and_allows_retry(self):
        self.send_email.side_effect = TencentCloudSDKException(
            'FailedOperation.InvalidTemplateID', 'not approved', 'request-failed',
        )
        with patch('catalog.mobile_accounts.secrets.randbelow', return_value=42):
            with self.assertLogs('catalog.account_email', level='WARNING'):
                response = self.post('account/email/send', {'email': 'person@example.org'})
        self.assertEqual(response.status_code, 503)
        challenge = EmailLoginChallenge.objects.get()
        self.assertEqual(challenge.digest, '')
        self.assertIsNone(challenge.sent_at)
        self.assertEqual(self.post('account/email/login', {
            'email': 'person@example.org', 'code': '000042',
        }).status_code, 400)
        self.assertFalse(get_user_model().objects.exists())
        self.send_email.side_effect = None
        user = get_user_model().objects.create_user(username='existing')
        LoginIdentity.objects.create(user=user, provider='email', subject='person@example.org')
        code = self.send_code('person@example.org')
        self.assertEqual(self.post('account/email/login', {
            'email': 'person@example.org', 'code': code,
        }).status_code, 200)

    @patch('catalog.apple_login.enabled', return_value=True)
    @patch('catalog.apple_login.verify', return_value=('apple-id', 'encrypted-token'))
    @patch('catalog.apple_login.revoke')
    def test_apple_binding_challenge_and_deletion(self, revoke, verify, _enabled):
        user, auth = self.password_session()
        copy = Copy.objects.create(edition=Edition.objects.create(owner=user, title='Existing'))
        challenge = self.post('account/apple/bind-challenge', auth=auth).json()
        proof = {'challenge': challenge['challenge'], 'identity_token': 'identity', 'authorization_code': 'code'}
        self.assertEqual(self.post('account/apple/login', proof).status_code, 400)
        verify.assert_not_called()
        self.assertEqual(self.post('account/apple/bind', proof, auth).status_code, 200)
        verify.assert_called_once_with('identity', 'code', challenge['nonce'])
        self.assertEqual(LoginIdentity.objects.get().user, user)
        sign_in_challenge = self.post('account/apple/challenge').json()
        response = self.post('account/apple/login', {**proof, 'challenge': sign_in_challenge['challenge']})
        apple_auth = self.auth(response)
        self.assertEqual(response.json()['username'], user.username)
        snapshot = self.client.get('/api/mobile/snapshot/', **apple_auth).json()
        self.assertEqual(snapshot['items'][0]['copy']['id'], copy.pk)
        self.assertEqual(get_user_model().objects.count(), 1)
        self.assertEqual(self.client.delete('/api/mobile/account/delete/', {'confirm': True},
                                           content_type='application/json', **auth).status_code, 200)
        revoke.assert_called_once_with('encrypted-token')
        self.assertFalse(Copy.objects.filter(pk=copy.pk).exists())
        self.assertEqual(self.client.get('/api/mobile/snapshot/', **auth).status_code, 401)

    @patch('catalog.apple_login.enabled', return_value=True)
    @patch('catalog.apple_login.verify', return_value=('unbound-apple-id', 'encrypted-token'))
    def test_apple_reauthentication_never_creates_an_account(self, _verify, _enabled):
        user, _ = self.password_session()
        challenge = self.post('account/apple/challenge').json()
        proof = {
            'challenge': challenge['challenge'], 'identity_token': 'identity', 'authorization_code': 'code',
            'expected_username': user.username,
        }
        self.assertEqual(self.post('account/apple/login', proof).status_code, 401)
        self.assertEqual(get_user_model().objects.count(), 1)
        self.assertFalse(LoginIdentity.objects.exists())

    def test_existing_session_can_bind_email_but_deletion_still_requires_recent_verification(self):
        user, auth = self.password_session()
        MobileToken.objects.update(created_at=timezone.now() - timedelta(minutes=11))
        email = 'new-binding@example.org'
        code = self.send_code(email)
        self.assertEqual(self.post('account/email/bind', {'email': email, 'code': 'bad'}, auth).status_code, 400)
        self.assertFalse(LoginIdentity.objects.filter(user=user).exists())
        self.assertEqual(self.post('account/email/bind', {'email': email, 'code': code}, auth).status_code, 200)
        self.assertTrue(LoginIdentity.objects.filter(user=user, provider='email', subject=email).exists())
        result = self.client.delete('/api/mobile/account/delete/', {'confirm': True},
                                    content_type='application/json', **auth)
        self.assertEqual(result.status_code, 403)
        user.refresh_from_db()

    @patch('catalog.apple_login.enabled', return_value=True)
    @patch('catalog.apple_login.verify', return_value=('new-apple-id', 'encrypted-token'))
    def test_existing_session_can_bind_apple_with_its_own_challenge(self, verify, _enabled):
        user, auth = self.password_session()
        _, other_auth = self.password_session('another-account')
        MobileToken.objects.update(created_at=timezone.now() - timedelta(days=7))
        challenge = self.post('account/apple/bind-challenge', auth=auth)
        self.assertEqual(challenge.status_code, 200)
        proof = {'challenge': challenge.json()['challenge'], 'identity_token': 'identity',
                 'authorization_code': 'code'}
        self.assertEqual(self.post('account/apple/bind', proof, other_auth).status_code, 400)
        verify.assert_not_called()
        self.assertEqual(self.post('account/apple/bind', proof, auth).status_code, 200)
        self.assertEqual(LoginIdentity.objects.get(provider='apple').user, user)

    def test_binding_still_requires_session_and_cannot_take_another_accounts_email(self):
        owner, _ = self.password_session()
        user, auth = self.password_session('another-account')
        MobileToken.objects.update(created_at=timezone.now() - timedelta(days=7))
        email = 'owned@example.org'
        LoginIdentity.objects.create(user=owner, provider='email', subject=email)
        self.assertEqual(self.post('account/email/bind', {'email': email, 'code': '123456'}).status_code, 401)
        self.assertEqual(self.post('account/apple/bind-challenge').status_code, 401)
        self.assertEqual(self.post('account/apple/bind').status_code, 401)
        self.assertEqual(self.post('account/email/bind', {
            'email': email, 'code': self.send_code(email),
        }, auth).status_code, 409)
        self.assertEqual(LoginIdentity.objects.get(subject=email).user, owner)
        self.assertFalse(LoginIdentity.objects.filter(user=user).exists())

    def unbind(self, provider, auth, confirm=True):
        return self.client.delete('/api/mobile/account/' + provider + '/unbind/', {'confirm': confirm},
                                  content_type='application/json', **auth)

    def test_last_identity_cannot_be_unbound_without_a_password(self):
        email = 'only@example.org'
        user = get_user_model().objects.create_user(username='only')
        LoginIdentity.objects.create(user=user, provider='email', subject=email)
        auth = self.auth(self.post('account/email/login', {'email': email, 'code': self.send_code(email)}))
        self.assertEqual(self.unbind('email', auth).status_code, 409)
        self.assertEqual(LoginIdentity.objects.count(), 1)
        self.assertFalse(self.client.get('/api/mobile/account/identities/', **auth).json()['has_password'])

    def test_email_unbinding_preserves_library_and_legacy_password(self):
        user, auth = self.password_session()
        copy = Copy.objects.create(edition=Edition.objects.create(owner=user, title='Keep this book'))
        LoginIdentity.objects.create(user=user, provider='email', subject='bound@example.org')
        self.assertTrue(self.client.get('/api/mobile/account/identities/', **auth).json()['has_password'])
        self.assertEqual(self.unbind('email', auth, confirm=False).status_code, 400)
        self.assertEqual(self.unbind('email', auth).status_code, 200)
        self.assertFalse(LoginIdentity.objects.filter(user=user).exists())
        self.assertTrue(Copy.objects.filter(pk=copy.pk, edition__owner=user).exists())
        self.auth(self.post('login', {'username': user.username, 'password': 'test-only-password'}))

    @patch('catalog.apple_login.revoke')
    def test_apple_unbinding_revokes_authorization_and_keeps_email(self, revoke):
        user, auth = self.password_session()
        user.set_unusable_password(); user.save()
        LoginIdentity.objects.create(user=user, provider='email', subject='keep@example.org')
        LoginIdentity.objects.create(user=user, provider='apple', subject='apple-subject',
                                     encrypted_refresh_token='encrypted-token')
        self.assertEqual(self.unbind('apple', auth).status_code, 200)
        revoke.assert_called_once_with('encrypted-token')
        self.assertTrue(LoginIdentity.objects.filter(user=user, provider='email').exists())
        self.assertEqual(self.unbind('email', auth).status_code, 409)

    @patch('catalog.apple_login.revoke')
    def test_unbinding_requires_fresh_session_and_preserves_failed_apple_revoke(self, revoke):
        from .apple_login import AppleUnavailable
        user, auth = self.password_session()
        LoginIdentity.objects.create(user=user, provider='apple', subject='apple-subject',
                                     encrypted_refresh_token='encrypted-token')
        MobileToken.objects.update(created_at=timezone.now() - timedelta(minutes=11))
        self.assertEqual(self.unbind('apple', auth).status_code, 403)
        revoke.assert_not_called()
        MobileToken.objects.update(created_at=timezone.now())
        revoke.side_effect = AppleUnavailable()
        self.assertEqual(self.unbind('apple', auth).status_code, 503)
        self.assertTrue(LoginIdentity.objects.filter(user=user, provider='apple').exists())


@override_settings(APPLE_CLIENT_ID='site.wuminglib.mylibrary')
class AppleVerificationTests(TestCase):
    def test_checks_signature_audience_and_nonce_before_token_exchange(self):
        import time
        from types import SimpleNamespace

        import jwt
        from cryptography.hazmat.primitives.asymmetric import rsa

        from . import apple_login

        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        now = int(time.time())
        claims = {
            'iss': apple_login.ISSUER, 'aud': 'site.wuminglib.mylibrary',
            'sub': 'apple-subject', 'iat': now, 'exp': now + 300, 'nonce': 'session-nonce',
        }
        token = jwt.encode(claims, key, algorithm='RS256')
        with patch.object(apple_login.KEYS, 'get_signing_key_from_jwt',
                          return_value=SimpleNamespace(key=key.public_key())), patch(
            'catalog.apple_login._exchange', return_value={'id_token': token, 'refresh_token': 'refresh'},
        ) as exchange:
            invalid = jwt.encode({**claims, 'aud': 'another-app'}, key, algorithm='RS256')
            with self.assertRaises(ValueError):
                apple_login.verify(invalid, 'code', 'session-nonce')
            with self.assertRaises(ValueError):
                apple_login.verify(token, 'code', 'wrong-nonce')
            exchange.assert_not_called()
            subject, stored = apple_login.verify(token, 'code', 'session-nonce')
            self.assertEqual(subject, 'apple-subject')
            self.assertNotEqual(stored, 'refresh')
            apple_login.revoke(stored)
            exchange.assert_called_with('revoke', {'token': 'refresh', 'token_type_hint': 'refresh_token'})
