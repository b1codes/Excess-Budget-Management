from django.conf import settings
from django.contrib import admin
from django.urls import path
from config.api import api

urlpatterns = [
    path("api/v1/", api.urls),
]

# Nothing registers a model with the admin yet, so in production it would only
# be a password form open to the internet, outside the API's rate limits.
if settings.ADMIN_ENABLED:
    urlpatterns.append(path("admin/", admin.site.urls))
