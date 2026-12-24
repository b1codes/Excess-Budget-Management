"""Field types shared by the request schemas.

Every string a client sends needs an upper bound: Firestore refuses documents
over 1 MiB, and Postgres refuses text longer than its column, both of which
would otherwise surface as a 500."""

from typing import Annotated

from pydantic import Field

Name = Annotated[str, Field(min_length=1, max_length=200)]
Description = Annotated[str, Field(max_length=2000)]
ColorHex = Annotated[str, Field(max_length=9)]
# A Unicode code point in the client's icon font. Drawing anything else crashes it.
IconCode = Annotated[int, Field(ge=0, le=0x10FFFF)]
# Fits a varchar(200). Postgres also has no way to store a NUL character.
ProfileText = Annotated[str, Field(max_length=200, pattern=r"^[^\x00]*$")]
