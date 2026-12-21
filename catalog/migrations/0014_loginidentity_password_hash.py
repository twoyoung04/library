from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [('catalog', '0013_login_identities')]

    operations = [
        migrations.AddField(
            model_name='loginidentity',
            name='password_hash',
            field=models.CharField(blank=True, db_default='', default='', editable=False, max_length=128),
        ),
    ]
