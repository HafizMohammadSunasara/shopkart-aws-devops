import tempfile, os
from fastapi.testclient import TestClient
from app import app
with tempfile.TemporaryDirectory() as d:
    os.environ.update(TEST_DB=d+"/test",ADMIN_TOKEN="demo")
    with TestClient(app) as c:
        assert c.get("/api/health").json()["ok"]
        assert len(c.get("/api/products").json())==8
        for items in [{},{"0":0},{"9":1},{"2":11}]:
            assert c.post("/api/orders",json={"items":items}).status_code==422
        result=c.post("/api/orders",json={"items":{"0":2},"total":0}).json()
        assert result["total"]==6998
        assert c.get("/api/admin").status_code==403
        data=c.get("/api/admin",headers={"Authorization":"Bearer demo"}).json()
        assert data["count"]==1 and data["orders"][0][0]==result["id"]
        print("API checks passed")
