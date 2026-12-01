#!/usr/bin/env python3
"""SlideSnap/KeynoteTemplate.plist 를 만든다 — KeynoteExporter 가 .key 를 찍어 낼 때 쓰는 틀.

틀로 쓸 .key 는 Keynote 에서 손으로 만든다(낮은 버전의 Keynote 로 만들수록 더 많은 버전에서 열린다.
지금 것은 Keynote 14.5):
  1. 새 발표 — 테마 '기본 검은색', 1920x1080
  2. 장표는 한 장만, 레이아웃 '빈 페이지', 그림 한 장만 올린다(발표자 노트는 비워 둔다)
  3. 저장한 뒤:  python3 scripts/make_keynote_template.py 틀.key

.key 는 ZIP 이고 Index/*.iwa 는 Snappy 로 눌린 protobuf 다. 앱에서 풀 일이 없도록 손댈 세 파일
(Document · Metadata · Slide)만 여기서 풀어 담고, 나머지는 그대로 담는다. 표준 라이브러리만 쓴다.
"""
import plistlib
import sys
import zipfile
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "SlideSnap" / "KeynoteTemplate.plist"


def unsnappy(buf):
    pos = n = shift = 0
    while True:
        b = buf[pos]; pos += 1
        n |= (b & 0x7F) << shift; shift += 7
        if not b & 0x80:
            break
    out = bytearray()
    while pos < len(buf):
        tag = buf[pos]; pos += 1
        kind = tag & 3
        if kind == 0:
            ln = tag >> 2
            if ln >= 60:
                nb = ln - 59
                ln = int.from_bytes(buf[pos:pos + nb], "little"); pos += nb
            ln += 1
            out += buf[pos:pos + ln]; pos += ln
            continue
        if kind == 1:
            ln = ((tag >> 2) & 7) + 4
            off = ((tag >> 5) << 8) | buf[pos]; pos += 1
        elif kind == 2:
            ln = (tag >> 2) + 1
            off = int.from_bytes(buf[pos:pos + 2], "little"); pos += 2
        else:
            ln = (tag >> 2) + 1
            off = int.from_bytes(buf[pos:pos + 4], "little"); pos += 4
        for _ in range(ln):
            out.append(out[-off])
    assert len(out) == n
    return bytes(out)


def decompress_iwa(data):
    pos = 0
    out = bytearray()
    while pos < len(data):
        assert data[pos] == 0
        ln = int.from_bytes(data[pos + 1:pos + 4], "little"); pos += 4
        out += unsnappy(data[pos:pos + ln]); pos += ln
    return bytes(out)


def varint(buf, pos):
    n = shift = 0
    while True:
        b = buf[pos]; pos += 1
        n |= (b & 0x7F) << shift; shift += 7
        if not b & 0x80:
            return n, pos


def parse(buf):
    pos = 0
    out = []
    while pos < len(buf):
        key, pos = varint(buf, pos)
        field, wire = key >> 3, key & 7
        if wire == 0:
            value, pos = varint(buf, pos)
        elif wire == 1:
            value = buf[pos:pos + 8]; pos += 8
        elif wire == 2:
            ln, pos = varint(buf, pos)
            value = buf[pos:pos + ln]; pos += ln
        elif wire == 5:
            value = buf[pos:pos + 4]; pos += 4
        else:
            raise ValueError(wire)
        out.append((field, wire, value))
    return out


def objects(raw):
    """[(id, type, payload)] — 객체마다 ArchiveInfo 다음에 본문이 온다."""
    pos = 0
    res = []
    while pos < len(raw):
        ln, pos = varint(raw, pos)
        info = parse(raw[pos:pos + ln]); pos += ln
        ident = next(v for f, _, v in info if f == 1)
        for f, _, v in info:
            if f == 2:
                message = {ff: vv for ff, _, vv in parse(v)}
                res.append((ident, message[1], raw[pos:pos + message[3]]))
                pos += message[3]
    return res


def ref(payload, *path):
    """payload 안의 path 로 내려가 참조(TSP.Reference { identifier = 1 })의 id 를 읽는다."""
    for field in path:
        payload = next(v for f, _, v in parse(payload) if f == field)
    return next(v for f, _, v in parse(payload) if f == 1)


def main():
    source = zipfile.ZipFile(sys.argv[1])
    names = [n for n in source.namelist() if not n.endswith("/")]
    slide_files = [n for n in names if n.startswith("Index/Slide") and n.endswith(".iwa")]
    assert len(slide_files) == 1, "틀에는 장표가 한 장만 있어야 한다"

    slide = decompress_iwa(source.read(slide_files[0]))
    document = decompress_iwa(source.read("Index/Document.iwa"))
    metadata = decompress_iwa(source.read("Index/Metadata.iwa"))

    slide_objects = objects(slide)
    slide_id = next(i for i, t, _ in slide_objects if t == 5)
    images = [(i, p) for i, t, p in slide_objects if t == 3005]
    assert len(images) == 1, "틀의 장표에는 그림이 한 장만 있어야 한다"
    image_id, image = images[0]
    note = next(p for _, t, p in slide_objects if t == 15)
    note_storage_id = ref(note, 1)
    image_data_id = ref(image, 11)
    thumb_data_id = ref(image, 12)

    node_id, node = next((i, p) for i, t, p in objects(document) if t == 4 and ref(p, 2) == slide_id)
    show_id = next(i for i, t, _ in objects(document) if t == 2)

    data_names = {}
    for f, _, v in parse(objects(metadata)[0][2]):
        if f == 4:
            info = {ff: vv for ff, _, vv in parse(v)}
            data_names[info[1]] = info.get(4, b"").decode()
    drop = {"Index/Document.iwa", "Index/Metadata.iwa", slide_files[0],
            "Metadata/Properties.plist", "Metadata/DocumentIdentifier",
            "Data/" + data_names[image_data_id], "Data/" + data_names[thumb_data_id]}
    files = {n: source.read(n) for n in names if n not in drop and not n.startswith("preview")}

    template = {
        "files": files,
        "slide": slide,
        "document": document,
        "metadata": metadata,
        "properties": plistlib.loads(source.read("Metadata/Properties.plist")),
        "slideID": slide_id,
        "nodeID": node_id,
        "showID": show_id,
        "imageID": image_id,
        "noteStorageID": note_storage_id,
        "imageDataID": image_data_id,
        "thumbDataID": thumb_data_id,
    }
    OUT.write_bytes(plistlib.dumps(template, fmt=plistlib.FMT_BINARY))
    print(OUT, OUT.stat().st_size, "bytes")
    for key, value in template.items():
        if isinstance(value, int):
            print(" ", key, value)
    print("  files", len(files))


if __name__ == "__main__":
    main()
