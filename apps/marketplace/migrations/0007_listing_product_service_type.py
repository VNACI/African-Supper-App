from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("marketplace", "0006_listing_images"),
    ]

    operations = [
        migrations.AddField(
            model_name="listing",
            name="listing_type",
            field=models.CharField(
                choices=[("product", "Product"), ("service", "Service")],
                default="product",
                max_length=10,
            ),
        ),
        migrations.AddField(
            model_name="listing",
            name="category",
            field=models.CharField(blank=True, max_length=60),
        ),
    ]
