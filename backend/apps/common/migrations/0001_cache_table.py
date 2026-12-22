"""Creates the table behind the default cache (see CACHES), so that `migrate`
is the only step a new environment needs. A no-op if it already exists."""

from django.core.management import call_command
from django.db import migrations

CACHE_TABLE = "django_cache"


def create_table(apps, schema_editor):
    call_command(
        "createcachetable", CACHE_TABLE, database=schema_editor.connection.alias, verbosity=0
    )


class Migration(migrations.Migration):
    initial = True
    dependencies = []
    operations = [
        migrations.RunPython(create_table, migrations.RunPython.noop),
    ]
