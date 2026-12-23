from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("notifications", "0007_birthdaypreference"),
    ]

    operations = [
        migrations.AddField(
            model_name="notification",
            name="push_sent_at",
            field=models.DateTimeField(blank=True, null=True),
        ),
        migrations.AddField(
            model_name="notification",
            name="push_attempts",
            field=models.PositiveSmallIntegerField(default=0),
        ),
        migrations.AddField(
            model_name="notification",
            name="push_next_attempt_at",
            field=models.DateTimeField(blank=True, null=True),
        ),
    ]
