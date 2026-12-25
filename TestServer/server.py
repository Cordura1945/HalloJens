"""Stellt Googles „Live Interactions API“ für die automatischen Tests nach.

Jede Nachricht der App wird gegen das offizielle Schema aus Googles Python-Paket (google-genai) geprüft,
ebenso jede Antwort. Das Szenario steht im Pfad, z. B. ws://localhost:8765/normal.
Unter http://localhost:8766/<szenario> steht, was der Server gesehen hat.
"""
import asyncio, base64, json, math, os, struct, sys, threading, time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, HTTPServer

import pydantic
from google.genai._gaos.types.interactions.clientevent import ClientEvent
from google.genai._gaos.types.interactions.serverevent import ServerEvent
from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed

CLIENT = pydantic.TypeAdapter(ClientEvent)
SERVER = pydantic.TypeAdapter(ServerEvent)
seen: dict[str, dict] = {}


def tone(seconds, gain=0.4):
    n = int(24000 * seconds)
    return b"".join(struct.pack("<h", int(math.sin(i * 0.05) * gain * 32767)) for i in range(n))


class Call:
    def __init__(self, ws, name):
        self.ws, self.name, self.count = ws, name, 0
        self.info = seen.setdefault(name, {"creates": [], "connects": [], "audio": 0, "silent": 0, "badSize": 0,
                                           "texts": [], "results": [], "completed": 0, "schemaErrors": []})

    async def send(self, **event):
        try:
            SERVER.validate_python(event)
        except Exception as e:
            self.info["schemaErrors"].append("server: " + str(e)[:300])
        await self.ws.send(json.dumps(event))

    async def say(self, text, seconds=1.0, source="model", stop=True):
        self.count += 1
        tid = f"tr_{id(self) % 9999}_{self.count}"
        await self.send(event_type="output.transcript.start", transcript_id=tid, source=source)
        if source == "model":
            await self.send(event_type="output.audio.start", mime_type="audio/pcm;rate=24000", stream_id="out_0")
            pcm = tone(seconds)
            for i in range(0, len(pcm), 9601 * 2):
                await self.send(event_type="output.audio.append", stream_id="out_0",
                                data=base64.b64encode(pcm[i:i + 9601 * 2]).decode())
        for word in text.split(" "):
            await self.send(event_type="output.transcript.delta", transcript_id=tid, text=word + " ",
                            transcription_type="final")
        await self.send(event_type="output.transcript.stop", transcript_id=tid)
        if source == "model" and stop:
            await self.send(event_type="output.audio.stop", stream_id="out_0")

    async def receive(self):
        event = json.loads(await self.ws.recv())
        try:
            CLIENT.validate_python(event)
        except Exception as e:
            self.info["schemaErrors"].append("app: " + str(e)[:300])
        kind = event["event_type"]
        if kind == "input.audio.append":
            pcm = base64.b64decode(event["data"])
            self.info["audio"] += 1
            self.info["silent"] += not any(pcm)
            self.info["badSize"] += len(pcm) != 3200
        elif kind == "interaction.create":
            self.info["creates"].append(event)
        elif kind == "interaction.connect":
            self.info["connects"].append(event["id"])
        elif kind == "input":
            self.info["texts"].append(event["content"][0]["text"])
        elif kind == "function_result":
            self.info["results"].append(event)
        elif kind == "interaction.complete":
            self.info["completed"] += 1
            await self.send(event_type="interaction.completed")
        return event

    async def fail(self, code, message, close=1011):
        await self.send(event_type="error", error={"code": code, "message": message})
        await self.ws.close(close, message[:100])


async def script(call, first):
    """Der Gesprächsablauf je Szenario."""
    try:
        await steps(call, first)
    except ConnectionClosed:
        pass  # Die App hat aufgelegt.


async def steps(call, first):
    name, model = call.name, first.get("model")
    if name == "normal" or name == "ui":
        await call.say("Hallo Jens, schön, dass du anrufst! Wie geht es dir heute?", 2.0)
        await asyncio.sleep(2.6)
        await call.say("Mir geht es gut, danke.", source="user")
        await call.send(event_type="function_call", call_id="c1", name="merken", arguments={"text": "Jens trinkt morgens gern Kaffee."})
        await asyncio.sleep(9 if name == "ui" else 0.4)
        await call.say("Das freut mich sehr. Ich merke mir, dass du morgens gern Kaffee trinkst.", 20.0 if name == "ui" else 1.5)
        await call.send(event_type="interaction.status_update", interaction_id="int_test", status="idle")
    elif name == "tschuess":
        await call.say("Tschüss Jens, bis bald!", 1.0)
        await call.send(event_type="function_call", call_id="c2", name="auflegen", arguments={})
    elif name in ("unterbrechen", "duplexunterbrechen"):
        await call.say("Es war einmal eine sehr lange Geschichte", 4.0, stop=False)
        await asyncio.sleep(0.6)
        await call.say("Warte mal kurz bitte", source="user")
        if name == "unterbrechen":
            await call.send(event_type="output.interrupted")
    elif name == "weiterreden":
        await call.say("Ich erzähle weiter", 2.0, stop=False)
        await asyncio.sleep(0.5)
        await call.say("ja genau richtig", source="user")
        await call.say("und weiter geht es", 1.5)
    elif name == "neuverbinden":
        await asyncio.sleep(0.6)
        await call.send(event_type="interaction.requires_reconnection")
    elif name == "abriss":
        await asyncio.sleep(0.6)
        call.ws.transport.abort()
    elif name == "tot":
        await asyncio.sleep(0.4)
        call.ws.transport.abort()
    elif name == "limitmittendrin":
        await asyncio.sleep(0.6)
        await call.fail("quota_exceeded", "You exceeded your current quota, limit: 5 requests per day")


async def handler(ws):
    call = Call(ws, ws.request.path.strip("/").split("?")[0] or "normal")
    call.info["key"] = ws.request.headers.get("x-goog-api-key")
    first = await call.receive()
    name = call.name
    if first["event_type"] == "interaction.connect":
        if name == "tot":
            return ws.transport.abort()
        await call.send(event_type="interaction.connected")
        await call.say("Da bin ich wieder.", 0.5)
    else:
        model = first["model"]
        if name == "duplexvoll" and "duplex" in model:
            return await call.fail("quota_exceeded", "Quota exceeded for metric: requests per day")
        if name == "allesvoll":
            return await call.fail("quota_exceeded", "Quota exceeded for metric: requests per day")
        if name == "bezahlt":
            return await call.fail("PERMISSION_DENIED", "This model requires the paid tier.", 1008)
        if name == "stimme" and first["generation_config"]["speech_config"][0].get("voice"):
            return await call.fail("INVALID_ARGUMENT", "Unknown voice name", 1007)
        if name == "stumm":
            await asyncio.sleep(60)
        await call.send(event_type="interaction.created", interaction_id="int_test")
        asyncio.create_task(script(call, first))
    while True:
        await call.receive()


async def guarded(ws):
    try:
        await handler(ws)
    except Exception as e:
        if "Closed" not in type(e).__name__:
            print("Fehler:", type(e).__name__, e, file=sys.stderr, flush=True)


def check_key(connection, request):
    if request.headers.get("x-goog-api-key") == "falsch":
        return connection.respond(HTTPStatus.BAD_REQUEST, '{"error":{"code":400,"message":"API key not valid."}}')


class Report(BaseHTTPRequestHandler):
    def do_GET(self):
        body = json.dumps(seen.get(self.path.strip("/"), {})).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


async def watch_lag():
    """Meldet, wenn der Testrechner selbst stockt. Dann sind langsame Tests kein Fehler der App."""
    while True:
        start = time.monotonic()
        await asyncio.sleep(0.1)
        lag = time.monotonic() - start - 0.1
        if lag > 0.5:
            print(f"Testrechner stockte {lag:.1f} s, Last {os.getloadavg()[0]:.0f}", time.strftime("%H:%M:%S"), flush=True)


async def main():
    asyncio.create_task(watch_lag())
    threading.Thread(target=HTTPServer(("127.0.0.1", 8766), Report).serve_forever, daemon=True).start()
    async with serve(guarded, "127.0.0.1", 8765, process_request=check_key, max_size=None):
        print("bereit", flush=True)
        await asyncio.Future()


if __name__ == "__main__":
    asyncio.run(main())
