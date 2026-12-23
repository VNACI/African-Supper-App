from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("notifications", "0008_notification_push_delivery"),
    ]

    operations = [
        migrations.CreateModel(
            name="AppReleaseState",
            fields=[
                ("key", models.CharField(max_length=32, primary_key=True, serialize=False)),
                ("build", models.PositiveIntegerField()),
                ("tag", models.CharField(max_length=100)),
                ("updated_at", models.DateTimeField(auto_now=True)),
            ],
        ),
    ]
