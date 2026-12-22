class ApiSecurityHeadersMiddleware:
    """Headers for JSON responses, which carry tokens and financial data: never
    cached, and inert if a browser is tricked into rendering one. HTML (the
    admin and the API docs) is left alone, since it needs scripts and styles."""

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        response = self.get_response(request)
        if response.get("Content-Type", "").startswith("application/json"):
            response.setdefault("Cache-Control", "no-store")
            response.setdefault(
                "Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'"
            )
        return response
