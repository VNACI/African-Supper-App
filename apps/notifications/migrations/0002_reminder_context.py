from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("notifications", "0001_initial")]
    operations = [
        migrations.AddField(
            model_name="reminder",
            name="target_type",
            field=models.CharField(
                blank=True,
                max_length=20,
                choices=[
                    ("", "None"),
                    ("chat", "Chat"),
                    ("message", "Message"),
                    ("group", "Group"),
                    ("group_message", "Group message"),
                    ("listing", "Listing"),
                ],
            ),
        ),
        migrations.AddField(
            model_name="reminder", name="target_id", field=models.UUIDField(blank=True, null=True)
        ),
        migrations.AddField(
            model_name="reminder", name="completed_at", field=models.DateTimeField(blank=True, null=True)
        ),
    ]
