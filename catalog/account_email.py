"""Send account verification codes through Tencent Cloud SES templates."""

import json
import logging

from django.conf import settings
from tencentcloud.common.credential import Credential
from tencentcloud.common.exception.tencent_cloud_sdk_exception import TencentCloudSDKException
from tencentcloud.common.profile.client_profile import ClientProfile
from tencentcloud.common.profile.http_profile import HttpProfile
from tencentcloud.ses.v20201002 import models
from tencentcloud.ses.v20201002.ses_client import SesClient

logger = logging.getLogger(__name__)


class EmailUnavailable(Exception):
    pass


def _template_id():
    try:
        return int(settings.TENCENT_SES_TEMPLATE_ID)
    except (TypeError, ValueError):
        return 0


def enabled():
    return bool(settings.MOBILE_EMAIL_ENABLED and _template_id() > 0 and all((
        settings.TENCENT_SES_SECRET_ID, settings.TENCENT_SES_SECRET_KEY,
        settings.TENCENT_SES_REGION, settings.DEFAULT_FROM_EMAIL,
    )))


def send_login_code(email, code):
    if not enabled():
        raise EmailUnavailable()
    request = models.SendEmailRequest()
    request.FromEmailAddress = settings.DEFAULT_FROM_EMAIL
    request.Destination = [email]
    request.Subject = '书隅账号验证码'
    request.TriggerType = 1
    request.Unsubscribe = '0'
    request.Template = models.Template()
    request.Template.TemplateID = _template_id()
    request.Template.TemplateData = json.dumps({'code': code})
    if settings.LIBRARY_SUPPORT_EMAIL:
        request.ReplyToAddresses = settings.LIBRARY_SUPPORT_EMAIL

    profile = ClientProfile(httpProfile=HttpProfile(
        protocol='https', endpoint='ses.tencentcloudapi.com', reqTimeout=8,
    ))
    try:
        client = SesClient(Credential(settings.TENCENT_SES_SECRET_ID, settings.TENCENT_SES_SECRET_KEY),
                           settings.TENCENT_SES_REGION, profile)
        response = client.SendEmail(request)
    except TencentCloudSDKException as exc:
        # Provider messages can echo request data. Log only diagnostic identifiers.
        logger.warning('Tencent SES rejected login email: code=%s request_id=%s',
                       exc.get_code(), exc.get_request_id())
        raise EmailUnavailable() from exc
    if not response.MessageId:
        logger.warning('Tencent SES returned no message ID: request_id=%s', response.RequestId)
        raise EmailUnavailable()
    # Acceptance is not delivery; these IDs support subsequent delivery investigation.
    logger.info('Tencent SES accepted login email: message_id=%s request_id=%s',
                response.MessageId, response.RequestId)
    return response.MessageId
