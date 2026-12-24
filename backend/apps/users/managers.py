from django.contrib.auth.base_user import BaseUserManager


class UserManager(BaseUserManager):
    use_in_migrations = True

    def get_by_natural_key(self, email):
        """The account for an address, ignoring case (mail providers do too).
        Django's authenticate() looks users up with this.

        Accounts that differ only by case may exist from before signup refused
        them, so an exact match wins.

        Rate limits count by email.lower(). Postgres compares in upper case, where
        "ı" (dotless i) is also an "I", so without the second check such
        spellings would each get attempts of their own at the same account.
        """
        matches = [
            u
            for u in self.filter(email__iexact=email).order_by("date_joined")
            if u.email.lower() == email.lower()
        ]
        if not matches:
            raise self.model.DoesNotExist
        return next((u for u in matches if u.email == email), matches[0])

    def _create(self, email, password, **extra):
        if not email:
            raise ValueError("Email is required")
        email = self.normalize_email(email)
        user = self.model(email=email, **extra)
        user.set_password(password)
        user.save(using=self._db)
        return user

    def create_user(self, email, password=None, **extra):
        extra.setdefault("is_staff", False)
        extra.setdefault("is_superuser", False)
        return self._create(email, password, **extra)

    def create_superuser(self, email, password=None, **extra):
        extra.setdefault("is_staff", True)
        extra.setdefault("is_superuser", True)
        return self._create(email, password, **extra)
