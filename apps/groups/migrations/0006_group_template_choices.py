from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("groups", "0005_group_workspace_collaboration")]

    operations = [
        migrations.AlterField(
            model_name="group",
            name="group_type",
            field=models.CharField(
                choices=[
                    ("religious", "Religious Groups"),
                    ("academic", "Academic Groups"),
                    ("osusu", "Osusu Groups"),
                    ("business", "Business Groups"),
                    ("family", "Family Groups"),
                    ("community", "Community Groups"),
                    ("association", "Association Groups"),
                    ("project", "Project Groups"),
                    ("sports", "Sports Groups"),
                    ("events", "Events & Planning Groups"),
                    ("church", "Church / Religious (legacy)"),
                    ("general", "General (legacy)"),
                ],
                default="general",
                max_length=32,
            ),
        ),
    ]
