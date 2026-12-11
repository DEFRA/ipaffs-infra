"""Plan and retire individual objects on a retained Classic Azure AI Search service."""

import json
import re
from http.client import HTTPException
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


_SEARCH_OBJECT = re.compile(
    r"/subscriptions/(?P<subscription>[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})"
    r"/resourceGroups/(?P<group>[a-z0-9][a-z0-9_.()-]{0,89})"
    r"/providers/Microsoft\.Search/searchServices/(?P<service>[a-z0-9][a-z0-9-]{0,58}[a-z0-9])"
    r"/(?P<collection>indexes|indexers|datasources)"
    r"/(?P<name>[a-z0-9](?:[a-z0-9_-]{0,126}[a-z0-9])?)",
    re.ASCII | re.IGNORECASE,
)
_SEARCH_NAME = re.compile(r"[a-z0-9](?:[a-z0-9_-]{0,126}[a-z0-9])?", re.ASCII)
_ETAG = re.compile(r'(?:W/)?"[\x21\x23-\x7e]+"', re.ASCII)
_SEARCH_API = "2025-09-01"
_ALIASES_API = "2026-04-01"
_NOT_FOUND = object()


def is_search_object(resource_id):
    return _SEARCH_OBJECT.fullmatch(resource_id) is not None


class SearchDecommission:
    def __init__(self, run_az, error_type):
        self.run_az = run_az
        self.error = error_type
        self._keys = {}

    def _target(self, resource_id):
        match = _SEARCH_OBJECT.fullmatch(resource_id)
        if not match:
            raise self.error(f"Invalid Azure Search object ID: {resource_id}")
        subscription, group, service, collection, name = match.groups()
        return (subscription.lower(), group.lower(), service.lower()), collection.lower(), name.lower()

    def _key(self, scope):
        subscription, group, service = scope
        if scope not in self._keys:
            operation = f"Read the admin key for Azure Search service {service} in {group}"
            result = self.run_az([
                "search", "admin-key", "show", "--resource-group", group, "--service-name", service,
                "--subscription", subscription, "--query", "primaryKey", "--output", "tsv",
                "--only-show-errors",
            ], operation)
            key = result.stdout.strip() if not result.returncode else ""
            if not key or any(not ("!" <= character <= "~") for character in key):
                raise self.error(f"{operation}: Azure CLI did not return an admin key")
            self._keys[scope] = key
        return self._keys[scope]

    def _request(self, scope, collection, operation, *, name=None, etag=None):
        path = collection if name is None else f"{collection}('{name}')"
        version = _ALIASES_API if collection == "aliases" else _SEARCH_API
        url = f"https://{scope[2]}.search.windows.net/{path}?api-version={version}"
        method = "DELETE" if etag is not None else "GET"
        request = Request(url, method=method, headers={"Accept": "application/json"})
        # urllib does not forward unredirected headers if the server redirects.
        request.add_unredirected_header("api-key", self._key(scope))
        if etag is not None:
            request.add_header("If-Match", etag)
        try:
            with urlopen(request, timeout=60) as response:
                if response.geturl() != url:
                    raise self.error(f"{operation}: unexpected Azure Search redirect")
                if method == "DELETE" and response.status == 204:
                    return True
                if method == "GET" and response.status == 200:
                    return json.load(response)
                raise self.error(f"{operation}: unexpected Azure Search HTTP {response.status}")
        except HTTPError as exc:
            with exc:
                # Only object reads/deletes can report absence. inspect() checks
                # a successful collection read before treating the 404 as absence.
                if exc.code == 404 and name is not None and exc.geturl() == url:
                    return _NOT_FOUND
                if exc.code == 412 and method == "DELETE":
                    raise self.error(f"{operation}: Azure Search object changed. Run a new plan.") from None
                raise self.error(f"{operation}: Azure Search returned HTTP {exc.code}") from None
        except (URLError, OSError, HTTPException):
            raise self.error(f"{operation}: could not complete the Azure Search request") from None
        except ValueError:
            raise self.error(f"{operation}: Azure Search returned invalid JSON") from None

    def _collection(self, scope, collection):
        operation = f"List Azure Search {collection} in {scope[2]}"
        payload = self._request(scope, collection, operation)
        if not isinstance(payload, dict) or not isinstance(payload.get("value"), list):
            raise self.error(f"{operation}: Azure Search did not return an object list")
        if any(payload.get(key) for key in ("@odata.nextLink", "@odata.nextlink", "nextLink",
                                            "@search.nextPageParameters")):
            raise self.error(f"{operation}: Azure Search returned an incomplete object list")
        for item in payload["value"]:
            if not isinstance(item, dict) or not self._valid_name(item.get("name")):
                raise self.error(f"{operation}: Azure Search returned an invalid object name")
        return payload["value"]

    @staticmethod
    def _valid_name(name):
        return isinstance(name, str) and _SEARCH_NAME.fullmatch(name) is not None

    def inspect(self, resource_id):
        scope, collection, name = self._target(resource_id)
        operation = f"Check {resource_id}"
        payload = self._request(scope, collection, operation, name=name)
        if payload is _NOT_FOUND:
            if any(item["name"] == name for item in self._collection(scope, collection)):
                raise self.error(f"{operation}: object GET returned 404 but the object is still listed")
            return None
        etag = payload.get("@odata.etag") if isinstance(payload, dict) else None
        if not isinstance(etag, str) or not _ETAG.fullmatch(etag) or payload.get("name") != name:
            raise self.error(f"{operation}: Azure Search did not return the requested object and its ETag")
        return etag

    def _verify_service_dependencies(self, scope, targets):
        indexes, indexers, sources = (
            {name for name, present in targets[collection].items() if present}
            for collection in ("indexes", "indexers", "datasources")
        )
        if not (indexes or sources or indexers):
            return
        service = scope[2]
        for indexer in self._collection(scope, "indexers"):
            name = indexer["name"]
            index = indexer.get("targetIndexName")
            source = indexer.get("dataSourceName")
            if not self._valid_name(index) or not self._valid_name(source):
                raise self.error(f"Azure Search indexer {service}/{name} returned invalid dependencies")
            if name in indexers:
                if index not in targets["indexes"]:
                    raise self.error(f"Azure Search indexer {service}/{name} targets unlisted index {index}")
                if source not in targets["datasources"]:
                    raise self.error(f"Azure Search indexer {service}/{name} uses unlisted data source {source}")
            elif index in indexes:
                raise self.error(f"Azure Search index {service}/{index} is referenced by indexer {name}")
            elif source in sources:
                raise self.error(f"Azure Search data source {service}/{source} is referenced by indexer {name}")
        if indexes:
            for alias in self._collection(scope, "aliases"):
                alias_indexes = alias.get("indexes")
                if not isinstance(alias_indexes, list) or not alias_indexes or not all(map(self._valid_name, alias_indexes)):
                    raise self.error(f"Azure Search alias {service}/{alias['name']} returned invalid indexes")
                for index in alias_indexes:
                    if index in indexes:
                        raise self.error(f"Azure Search index {service}/{index} is referenced by alias {alias['name']}")

    def verify_dependencies(self, resources, planned_present):
        present = {resource_id.lower() for resource_id in planned_present}
        by_service = {}
        for resource_id in resources:
            if is_search_object(resource_id):
                scope, collection, name = self._target(resource_id)
                targets = by_service.setdefault(scope, {"indexes": {}, "indexers": {}, "datasources": {}})
                targets[collection][name] = resource_id.lower() in present
        for scope, targets in by_service.items():
            self._verify_service_dependencies(scope, targets)

    def delete(self, resource_id, etag):
        scope, collection, name = self._target(resource_id)
        operation = f"Delete {resource_id}"
        if not isinstance(etag, str) or not _ETAG.fullmatch(etag):
            raise self.error(f"{operation}: plan does not contain a valid Azure Search ETag")
        current = self.inspect(resource_id)
        if current is None:
            return False
        if current != etag:
            raise self.error(f"{operation}: Azure Search object changed. Run a new plan.")
        if collection != "indexers":
            self.verify_dependencies([resource_id], [resource_id])
        deleted = self._request(scope, collection, operation, name=name, etag=etag)
        if self.inspect(resource_id) is not None:
            raise self.error(f"{operation}: Azure Search object is still present after deletion")
        return deleted is True
