from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("authentication", "0005_otpgate")]
    operations = [
        migrations.AddField(
            model_name="device",
            name="refresh_retry_token_hash",
            field=models.CharField(max_length=64, blank=True, default=""),
        ),
        migrations.AddField(
            model_name="device",
            name="refresh_retry_key_hash",
            field=models.CharField(max_length=64, blank=True, default=""),
        ),
        migrations.AddField(
            model_name="device", name="refresh_retry_claims", field=models.JSONField(default=dict, blank=True)
        ),
    ]
