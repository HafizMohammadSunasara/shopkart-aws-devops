import os, json, secrets, sqlite3
from contextlib import contextmanager
from fastapi import FastAPI, Header, HTTPException
from pydantic import BaseModel, Field
from fastapi.staticfiles import StaticFiles

app = FastAPI()
products = [
    dict(id=str(i), name=name, price=price, icon=icon)
    for i,(name,price,icon) in enumerate([
        ("Studio headphones",3499,"🎧"),("Motion watch",2499,"⌚"),
        ("Field camera",8999,"📷"),("Arc keyboard",1999,"⌨️"),
        ("Pocket speaker",1299,"📻"),("Travel pack",1599,"🎒"),
        ("Orbit mouse",799,"🖱️"),("Play controller",2299,"🎮")])]
prices = {p["id"]:p["price"] for p in products}

@contextmanager
def db():
    if os.getenv("TEST_DB"):
        conn = sqlite3.connect(os.environ["TEST_DB"])
    else:
        import psycopg
        conn = psycopg.connect(connect_timeout=5, sslmode="require")
    try:
        with conn:
            yield conn
    finally:
        conn.close()

@app.on_event("startup")
def init():
    if os.getenv("SHOP_SCHEMA_READY") == "1" and not os.getenv("TEST_DB"):
        with db() as c:
            c.execute("SELECT id FROM orders LIMIT 0")
        return
    with db() as c:
        c.execute("""CREATE TABLE IF NOT EXISTS orders(
        id TEXT PRIMARY KEY, items TEXT NOT NULL, total INTEGER NOT NULL,
        created TIMESTAMP DEFAULT CURRENT_TIMESTAMP)""")

@app.get("/api/health")
def health():
    with db() as c:
        c.execute("SELECT 1")
    return {"ok":True, "release":os.getenv("RELEASE","dev")}

@app.get("/api/products")
def catalogue():
    return products

class Cart(BaseModel):
    items: dict[str,int] = Field(min_length=1,max_length=8)

@app.post("/api/orders", status_code=201)
def checkout(cart:Cart):
    if any(k not in prices or not 1<=v<=10 for k,v in cart.items.items()):
        raise HTTPException(422,"Invalid product or quantity")
    total = sum(prices[k]*v for k,v in cart.items.items())
    ref = secrets.token_hex(6)
    with db() as c:
        sql = "INSERT INTO orders(id,items,total) VALUES (?,?,?)"
        if not isinstance(c,sqlite3.Connection):
            sql = sql.replace("?","%s")
        c.execute(sql,(ref,json.dumps(cart.items),total))
    return dict(id=ref,total=total)

@app.get("/api/admin")
def admin(authorization:str=Header("")):
    token = os.getenv("ADMIN_TOKEN")
    if not token or not secrets.compare_digest(authorization,"Bearer "+token):
        raise HTTPException(403)
    with db() as c:
        count,revenue=c.execute("SELECT count(*),coalesce(sum(total),0) FROM orders").fetchone()
        rows=c.execute("SELECT id,total,created FROM orders ORDER BY created DESC LIMIT 20").fetchall()
    return dict(count=count,revenue=revenue,orders=rows)

app.mount("/", StaticFiles(directory="web", html=True))
