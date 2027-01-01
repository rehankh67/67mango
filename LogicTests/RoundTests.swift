import XCTest
@testable import SuperiorNotes

/// Small notes in other apps' formats, made from how each format is laid out (no one's real notes).
enum ForeignFixture {
    static let note = Data(base64Encoded: "UEsDBBQAAAAAAAAAIVzCQj48BAkAAAQJAAAUAAAAV2VlayAzL1Nlc3Npb24ucGxpc3RicGxpc3QwMNQBAgMEBQalqFkkYXJjaGl2ZXJYJG9iamVjdHNUJHRvcFgkdmVyc2lvbl8QD0dMS2V5ZWRBcmNoaXZlcq8QNAcIDhESExQVFhcYHi8yMzQ1Nj9AQUJDRE1OUVJTWl1eX2JqbW5vcHN2eYGCg4iLjpKbnp9VJG51bGzSCQoLDFgkY2xhc3Nlc1okY2xhc3NuYW1logwNXE5TRGljdGlvbmFyeVhOU09iamVjdNIJCg8QohANV05TQXJyYXlIBAAAAAQAAABPEEAAAAAAAADIQgAAIEEAAMhCAACgQQAAyEIAAPBBAADIQgAAAAAAYFFEAAAgQQBgUUQAAKBBAGBRRAAA8EEAYFFETxAQAACAPwAAAD8AAIA/AACAP0gAAABAAACgQUj/AAD//9YKgEIDBE8RAg9icGxpc3QwMNIBAgMEVWluZGV4WGlua0dyb3VwEADSBQYHDV8QD2lua0dyb3VwT2JqZWN0c1l0cmFuc2Zvcm2hCNIJCgsMVm9iamVjdFR0eXBlTxEBaGJwbGlzdDAw1AECAwQFBhcaWSRhcmNoaXZlclgkb2JqZWN0c1QkdG9wWCR2ZXJzaW9uXxAPR0xLZXllZEFyY2hpdmVyogcIVSRudWxs1wkKCwwNDg8QERITFBUWXGN1cnZlc2NvbG9yc18QFmN1cnZlc2ZyYWN0aW9uYWx3aWR0aHNfEA9jdXJ2ZXNudW1wb2ludHNcY3VydmVzcG9pbnRzXGN1cnZlc3N0eWxlc1tjdXJ2ZXN3aWR0aFludW1jdXJ2ZXNEAAD//0gAAIA/AACAP0QEAAAATxAgAAAAAAAAAAAAAIA/AAAAAAAAAEAAAAAAAABAQAAAAABBA0QAAIA/EAHRGBlUcm9vdIABEgABhqAACAARABsAJAApADIARABHAE0AXABpAIIAlAChAK4AugDEAMkA0gDXAPoA/AEBAQMBBgELAQ0AAAAAAAACAQAAAAAAAAAbAAAAAAAAAAAAAAAAAAABEhABpg4DAw4PEBACEDIQyAAIAA0AEwAcAB4AIwA1AD8AQQBGAE0AUgG+AcABxwHJAcsAAAAAAAACAQAAAAAAAAARAAAAAAAAAAAAAAAAAAABzdIZGhscViRjbGFzc1pOUy5vYmplY3RzgAKhHYAJ2B8gISIjJCUmJygpKissLS5cY3VydmVzY29sb3JzXxAWY3VydmVzZnJhY3Rpb25hbHdpZHRoc18QD2N1cnZlc251bXBvaW50c1xjdXJ2ZXNwb2ludHNcY3VydmVzc3R5bGVzW2N1cnZlc3dpZHRoXGdyb3Vwc0FycmF5c1ludW1jdXJ2ZXOAB4AFgAOABIAIgAaAChAC0TAxW1NwYXRpYWxIYXNogAteSGVsdmV0aWNhLUJvbGQjQDIAAAAAAABfEBNOU0ZvbnROYW1lQXR0cmlidXRlXxATTlNGb250U2l6ZUF0dHJpYnV0ZdMZNxo4OTxXTlMua2V5c4ABojo7gA+AEKI9PoANgA5WezAsIDV9WTAsMC41LDEsMV8QEHN1YlJhbmdlUmFuZ2VLZXlfEA9zdWJSYW5nZUZvbnRLZXlfEB1zdWJSYW5nZUNvbG9yQ3Jvc3NQbGF0Zm9ybUtledMZNxo4RUmjRkdIgBSAFYAWo0pLTIASgBGAE1VIZWxsb9IZGhtPoVCAF1lzdHJpbmdLZXlcc3ViUmFuZ2VzS2V50xk3GjhUV6JVVoAagBuiWFmAGIAZ0gkKW1yiXA1fEBRUZXh0QmxvY2tNZWRpYU9iamVjdFp7MTAwLCAzMDB9WXsyMDAsIDUwfdFgYV8QEGF0dHJpYnV0ZWRTdHJpbmeAHNQZY2RlZmdoaV5kb2N1bWVudE9yaWdpbll0ZXh0U3RvcmVfEBN1bnNjYWxlZENvbnRlbnRTaXplgB2AHoAggB/SCQprbKJsDV8QEEltYWdlTWVkaWFPYmplY3RbezEwLCA5ODcuNX1ZezEyMCwgOTB9XxASSW1hZ2VzL0ltYWdlIDEucG5n0XFyXHJlbGF0aXZlUGF0aIAl0XR1XxAXa0ltYWdlT2JqZWN0U25hcHNob3RLZXmAJtF3eF8QGUZpZ3VyZUJhY2tncm91bmRPYmplY3RLZXmAJ9UZY3p7ZXx9fn+AVmZpZ3VyZV8QD3JvdGF0aW9uRGVncmVlc4AigCOAKCMAAAAAAAAAAIAkE3//////////XxAba1BhZ2VMYXlvdXRQREZQYWdlTnVtYmVyS2V50xk3GjiEhqGFgCuhh4Aq0YmKXxAccGFnZVdpZHRoSW5Eb2N1bWVudENvb3Jkc0tleSNAgsAAAAAAANIZGhuMoo2NgCzSGRobj6KQkYAhgCnUk5SVlpeYmZpfEBNIYW5kd3JpdGluZyBPdmVybGF5XG1lZGlhT2JqZWN0c18QD3BhZ2VMYXlvdXRBcnJheVtyZWZsb3dTdGF0ZYAMgC+ALoAt0gkKnJ2inQ1fEBFOb3RlVGFraW5nU2Vzc2lvblxTZXNzaW9uIG5hbWXTGaChoqOkVG5hbWVYcmljaFRleHSAMYAygDDRpqdUcm9vdIAzEgABhqAACAARABsAJAApADIARAB7AIEAhgCPAJoAnQCqALMAuAC7AMMAzAEPASIBKwE0ATcDSgNPA1YDYQNjA2UDZwN4A4UDngOwA70DygPWA+MD7QPvA/ED8wP1A/cD+QP7A/0EAAQMBA4EHQQmBDwEUgRZBGEEYwRmBGgEagRtBG8EcQR4BIIElQSnBMcEzgTSBNQE1gTYBNwE3gTgBOIE6ATtBO8E8QT7BQgFDwUSBRQFFgUZBRsFHQUiBSUFPAVHBVEFVAVnBWkFcgWBBYsFoQWjBaUFpwWpBa4FsQXEBdAF2gXvBfIF/wYBBgQGHgYgBiMGPwZBBkwGUwZlBmcGaQZrBnQGdgZ/Bp0GpAamBqgGqgasBq8GzgbXBtwG3wbhBuYG6QbrBu0G9gcMBxkHKwc3BzkHOwc9Bz8HRAdHB1sHaAdvB3QHfQd/B4EHgweGB4sHjQAAAAAAAAIBAAAAAAAAAKkAAAAAAAAAAAAAAAAAAAeSUEsDBBQAAAAAAAAAIVxyZq1fogAAAKIAAAAVAAAAV2VlayAzL21ldGFkYXRhLnBsaXN0YnBsaXN0MDDUAQIDBAUGDA9ZJGFyY2hpdmVyWCRvYmplY3RzVCR0b3BYJHZlcnNpb25fEA9OU0tleWVkQXJjaGl2ZXKjBwgLVSRudWxs0QkKWG5vdGVOYW1lgAJWV2VlayAz0Q0OVHJvb3SAARIAAYagCBEbJCkyREhOUVpcY2ZrbQAAAAAAAAEBAAAAAAAAABAAAAAAAAAAAAAAAAAAAAByUEsDBBQAAAAAAAAAIVwmpJUHRgAAAEYAAAAZAAAAV2VlayAzL0ltYWdlcy9JbWFnZSAxLnBuZ4lQTkcNChoKAAAADUlIRFIAAAABAAAAAQgGAAAAHxXEiQAAAA1JREFUeNpj/M/AUA8ABIUBgISpjCEAAAAASUVORK5CYIJQSwECFAMUAAAAAAAAACFcwkI+PAQJAAAECQAAFAAAAAAAAAAAAAAAgAEAAAAAV2VlayAzL1Nlc3Npb24ucGxpc3RQSwECFAMUAAAAAAAAACFccmatX6IAAACiAAAAFQAAAAAAAAAAAAAAgAE2CQAAV2VlayAzL21ldGFkYXRhLnBsaXN0UEsBAhQDFAAAAAAAAAAhXCaklQdGAAAARgAAABkAAAAAAAAAAAAAAIABCwoAAFdlZWsgMy9JbWFnZXMvSW1hZ2UgMS5wbmdQSwUGAAAAAAMAAwDMAAAAiAoAAAAA")!
    static let noteful = Data(base64Encoded: "qrvM3gADAAUAAAAKTXkgbm90ZWZ1bAACAAcAAABXAAAEBwAAAAEAAABLAAEABQAAAAJwMQACAAcAAAAMAAAABQAAAARhbm4xAAQABwAAABwAAAASAAAAAAABACFAkTAAAAAAAECXcAAAAAAAAAUABQAAAAFhAAEAEgAAARgAAgAGAAAAoPECAAAAAAAAAAAAAAAAAAAAAD/wAAAAAAAAP/AAAAAAAAAAAQAAAAAAAAAA8QEAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFAAAAAEAAAAAAAAAAAAAAAAAAAAZCyAAAQkgAAENIAAAAAAAAP8AAAAAAAAAAAAAAAAAzMwAAAABmZgAAAACZmQAAAADMzAAAAAD//wAAAAAABQAHAAABQAAABAcAAAACAAAAmAACAAcAAAAwAAEEIAAAAAVAf0AAAAAAAECCwAAAAAAAQFkAAAAAAABAVAAAAAAAAAAAAAAAAAAAAAUAAgAAAAAAAAAJAAYABwAAAEwAAQASAAAAAwAHAAcAAAA8AAIAIEAQAAAAAAAAAAcABwAAACgAAAQgAAAABD/wAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/wAAAAAAAAAAAAmAACAAcAAAAwAAEEIAAAAAVAcsAAAAAAAECMIAAAAAAAQGkAAAAAAABATgAAAAAAAAAAAAAAAAAAAAUAAgAAAAAAAAAKAAYABwAAAEwAAQASAAAAAgAEAAcAAAA8AAIEBQAAAAEAAAAISGkgdGhlcmUAAwQSAAAAAQAAAAEABAQSAAAAAQAAAAoACgQgAAAAAUA+AAAAAAAAAAIEBQAAAAEAAAABbQAKBAUAAAADAAAAA246bQAAAANkOm0AAAAEYW5uMQALBAIAAAADAAAAAAAAAAQAAAAAAAAAFgAAAAAAAAB1AAwEAgAAAAMAAAAAAAAAEgAAAAAAAABfAAAAAAAAAfiqu8zeAAAAAAAAAm0AAABr")!
    static let rm = Data(base64Encoded: "cmVNYXJrYWJsZSAubGluZXMgZmlsZSwgdmVyc2lvbj02ICAgICAgICAgIBoAAAAAAQEEHwABLwEKPwAATwAAVAAAAABsBAAAAAIvAAtsAAAAAAECBR8ACy8BDT8BDE8AAFQAAAAAbFYAAAADFBEAAAAkAAAAADgAAAAAAAAAQEQAAAAAXDgAAAAAAC/EAAD6QwAACAAAgAAAFsQAAPpDAAAIAACAAAD6wwAA+kMAAAgAAIAAAMjDAAD6QwAACAAAgGwAAAAAAQIFHwALLwEMPwAATwAAVAAAAABsVgAAAAMUBgAAACQAAAAAOAAAAAAAAABARAAAAABcOAAAAAAAL8QAAPpDAAAIAACAAAAWxAAA+kMAAAgAAIAAAPrDAAD6QwAACAAAgAAAyMMAAPpDAAAIAACATgAAAAABAQcfAAAsLAAAABwnAAAAHCIAAAABDBwAAAAvARQ/AABPAABUAAAAAGwJAAAABwFPbmUKVHdvPBAAAAAAAAAAAEB9wAAAAAAAQG1ARAAAakQ=")!
    static let rmdoc = Data(base64Encoded: "UEsDBBQAAAAAAAAAIVzjaz8m/gAAAP4AAAALAAAAYWJjLmNvbnRlbnR7ImZpbGVUeXBlIjogIm5vdGVib29rIiwgIm9yaWVudGF0aW9uIjogInBvcnRyYWl0IiwgImNQYWdlcyI6IHsicGFnZXMiOiBbeyJpZCI6ICJwMiIsICJpZHgiOiB7InZhbHVlIjogImJiIn19LCB7ImlkIjogInAxIiwgImlkeCI6IHsidmFsdWUiOiAiYmEifSwgInRlbXBsYXRlIjogeyJ2YWx1ZSI6ICJQIExpbmVzIG1lZGl1bSJ9fSwgeyJpZCI6ICJweCIsICJpZHgiOiB7InZhbHVlIjogImJjIn0sICJkZWxldGVkIjogeyJ2YWx1ZSI6IDF9fV19fVBLAwQUAAAAAAAAACFcZZUdoxgAAAAYAAAADAAAAGFiYy5tZXRhZGF0YXsidmlzaWJsZU5hbWUiOiJSZW1hcmsifVBLAwQUAAAAAAAAACFcd2rSwosBAACLAQAACQAAAGFiYy9wMS5ybXJlTWFya2FibGUgLmxpbmVzIGZpbGUsIHZlcnNpb249NiAgICAgICAgICAaAAAAAAEBBB8AAS8BCj8AAE8AAFQAAAAAbAQAAAACLwALbAAAAAABAgUfAAsvAQ0/AQxPAABUAAAAAGxWAAAAAxQRAAAAJAAAAAA4AAAAAAAAAEBEAAAAAFw4AAAAAAAvxAAA+kMAAAgAAIAAABbEAAD6QwAACAAAgAAA+sMAAPpDAAAIAACAAADIwwAA+kMAAAgAAIBsAAAAAAECBR8ACy8BDD8AAE8AAFQAAAAAbFYAAAADFAYAAAAkAAAAADgAAAAAAAAAQEQAAAAAXDgAAAAAAC/EAAD6QwAACAAAgAAAFsQAAPpDAAAIAACAAAD6wwAA+kMAAAgAAIAAAMjDAAD6QwAACAAAgE4AAAAAAQEHHwAALCwAAAAcJwAAABwiAAAAAQwcAAAALwEUPwAATwAAVAAAAABsCQAAAAcBT25lClR3bzwQAAAAAAAAAABAfcAAAAAAAEBtQEQAAGpEUEsBAhQDFAAAAAAAAAAhXONrPyb+AAAA/gAAAAsAAAAAAAAAAAAAAIABAAAAAGFiYy5jb250ZW50UEsBAhQDFAAAAAAAAAAhXGWVHaMYAAAAGAAAAAwAAAAAAAAAAAAAAIABJwEAAGFiYy5tZXRhZGF0YVBLAQIUAxQAAAAAAAAAIVx3atLCiwEAAIsBAAAJAAAAAAAAAAAAAACAAWkBAABhYmMvcDEucm1QSwUGAAAAAAMAAwCqAAAAGwMAAAAA")!
    static let xopp = Data(base64Encoded: "PD94bWwgdmVyc2lvbj0iMS4wIj8+PHhvdXJuYWwgY3JlYXRvcj0ieCIgZmlsZXZlcnNpb249IjQiPjx0aXRsZS8+PHBhZ2Ugd2lkdGg9IjYwMCIgaGVpZ2h0PSI4MDAiPjxiYWNrZ3JvdW5kIHR5cGU9InNvbGlkIiBjb2xvcj0iI2ZmZmZmZmZmIiBzdHlsZT0iZ3JhcGgiLz48bGF5ZXI+PHN0cm9rZSB0b29sPSJwZW4iIGNvbG9yPSIjMzMzM2NjZmYiIHdpZHRoPSIxLjUgMSAyIj4xMCAyMCAzMCA0MCA1MCA2MDwvc3Ryb2tlPjxzdHJva2UgdG9vbD0iaGlnaGxpZ2h0ZXIiIGNvbG9yPSJ5ZWxsb3ciIHdpZHRoPSI4Ij4xMCA5MCAyMDAgOTA8L3N0cm9rZT48c3Ryb2tlIHRvb2w9ImVyYXNlciIgY29sb3I9IndoaXRlIiB3aWR0aD0iOCI+MSA5IDIgOTwvc3Ryb2tlPjx0ZXh0IGZvbnQ9IlNhbnMgQm9sZCIgc2l6ZT0iMTQiIHg9IjQwIiB5PSIzMDAiIGNvbG9yPSIjZmYwMDAwZmYiPmEgJmx0OyBiPC90ZXh0PjwvbGF5ZXI+PC9wYWdlPjwveG91cm5hbD4=")!
    static let excalidraw = Data(base64Encoded: "eyJ0eXBlIjogImV4Y2FsaWRyYXciLCAidmVyc2lvbiI6IDIsICJlbGVtZW50cyI6IFt7InR5cGUiOiAiZnJhbWUiLCAiaWQiOiAiZjEiLCAieCI6IDAsICJ5IjogMCwgIndpZHRoIjogODAwLCAiaGVpZ2h0IjogNjAwLCAibmFtZSI6ICJQYWdlIDEifSwgeyJ0eXBlIjogImZyZWVkcmF3IiwgImlkIjogImEiLCAieCI6IDEwMCwgInkiOiAxMDAsICJ3aWR0aCI6IDUwLCAiaGVpZ2h0IjogMTAsICJmcmFtZUlkIjogImYxIiwgInN0cm9rZUNvbG9yIjogIiNlMDMxMzEiLCAic3Ryb2tlV2lkdGgiOiAyLCAib3BhY2l0eSI6IDEwMCwgInBvaW50cyI6IFtbMCwgMF0sIFsxMCwgNV0sIFs1MCwgMTBdXSwgInByZXNzdXJlcyI6IFswLjUsIDEsIDAuNV0sICJzaW11bGF0ZVByZXNzdXJlIjogZmFsc2UsICJhbmdsZSI6IDB9LCB7InR5cGUiOiAicmVjdGFuZ2xlIiwgImlkIjogImIiLCAieCI6IDEwMDAsICJ5IjogNTAsICJ3aWR0aCI6IDIwMCwgImhlaWdodCI6IDEwMCwgInN0cm9rZUNvbG9yIjogIiMxZTFlMWUiLCAiYmFja2dyb3VuZENvbG9yIjogIiNhNWQ4ZmYiLCAic3Ryb2tlV2lkdGgiOiAxLCAiYW5nbGUiOiAwLCAib3BhY2l0eSI6IDEwMH0sIHsidHlwZSI6ICJ0ZXh0IiwgImlkIjogImMiLCAieCI6IDEwMDAsICJ5IjogMjAwLCAid2lkdGgiOiA5MCwgImhlaWdodCI6IDI1LCAidGV4dCI6ICJsYWJlbCIsICJmb250U2l6ZSI6IDIwLCAic3Ryb2tlQ29sb3IiOiAiIzFlMWUxZSIsICJhbmdsZSI6IDB9LCB7InR5cGUiOiAibGluZSIsICJpZCI6ICJkZCIsICJpc0RlbGV0ZWQiOiB0cnVlLCAieCI6IDAsICJ5IjogMCwgInBvaW50cyI6IFtbMCwgMF0sIFs5LCA5XV19XSwgImZpbGVzIjoge319")!
    static let tldr = Data(base64Encoded: "eyJ0bGRyYXdGaWxlRm9ybWF0VmVyc2lvbiI6IDEsICJzY2hlbWEiOiB7fSwgInJlY29yZHMiOiBbeyJ0eXBlTmFtZSI6ICJwYWdlIiwgImlkIjogInBhZ2U6MSIsICJpbmRleCI6ICJhMSIsICJuYW1lIjogIlAifSwgeyJ0eXBlTmFtZSI6ICJzaGFwZSIsICJpZCI6ICJzaGFwZTpnIiwgInR5cGUiOiAiZ3JvdXAiLCAieCI6IDEwMCwgInkiOiAxMDAsICJyb3RhdGlvbiI6IDAsICJwYXJlbnRJZCI6ICJwYWdlOjEiLCAiaW5kZXgiOiAiYTEiLCAicHJvcHMiOiB7fX0sIHsidHlwZU5hbWUiOiAic2hhcGUiLCAiaWQiOiAic2hhcGU6MSIsICJ0eXBlIjogImRyYXciLCAieCI6IDEwLCAieSI6IDAsICJyb3RhdGlvbiI6IDAsICJwYXJlbnRJZCI6ICJzaGFwZTpnIiwgImluZGV4IjogImExIiwgInByb3BzIjogeyJjb2xvciI6ICJyZWQiLCAic2l6ZSI6ICJtIiwgImlzUGVuIjogdHJ1ZSwgImlzQ2xvc2VkIjogZmFsc2UsICJzZWdtZW50cyI6IFt7InR5cGUiOiAiZnJlZSIsICJwb2ludHMiOiBbeyJ4IjogMCwgInkiOiAwLCAieiI6IDAuNX0sIHsieCI6IDQwLCAieSI6IDIwLCAieiI6IDAuOH1dfV19fSwgeyJ0eXBlTmFtZSI6ICJzaGFwZSIsICJpZCI6ICJzaGFwZToyIiwgInR5cGUiOiAiZ2VvIiwgIngiOiAzMDAsICJ5IjogMzAwLCAicm90YXRpb24iOiAwLCAicGFyZW50SWQiOiAicGFnZToxIiwgImluZGV4IjogImEyIiwgInByb3BzIjogeyJnZW8iOiAiZWxsaXBzZSIsICJ3IjogMTAwLCAiaCI6IDYwLCAiY29sb3IiOiAiYmx1ZSIsICJzaXplIjogInMiLCAiZmlsbCI6ICJzZW1pIiwgInRleHQiOiAiaGV5In19XX0=")!
    static let rnote = Data(base64Encoded: "eyJ2ZXJzaW9uIjogIjAuOS4wIiwgImRhdGEiOiB7ImRvY3VtZW50IjogeyJmb3JtYXQiOiB7IndpZHRoIjogNzk0LCAiaGVpZ2h0IjogMTEyMywgImRwaSI6IDk2fSwgImJhY2tncm91bmQiOiB7InBhdHRlcm4iOiAiZ3JpZCJ9fSwgInN0b3JlX3NuYXBzaG90IjogeyJzdHJva2VfY29tcG9uZW50cyI6IFt7InZhbHVlIjogeyJicnVzaHN0cm9rZSI6IHsicGF0aCI6IHsic3RhcnQiOiB7InBvcyI6IFs1MCwgNjBdLCAicHJlc3N1cmUiOiAwLjV9LCAic2VnbWVudHMiOiBbeyJsaW5ldG8iOiB7ImVuZCI6IHsicG9zIjogWzE1MCwgNjBdLCAicHJlc3N1cmUiOiAxfX19LCB7ImN1YmJlenRvIjogeyJjcDEiOiBbMTcwLCA2MF0sICJjcDIiOiBbMjAwLCA5MF0sICJlbmQiOiB7InBvcyI6IFsyMDAsIDEyMF0sICJwcmVzc3VyZSI6IDAuNX19fV19LCAic3R5bGUiOiB7InNtb290aCI6IHsic3Ryb2tlX3dpZHRoIjogMywgInN0cm9rZV9jb2xvciI6IHsiciI6IDAsICJnIjogMCwgImIiOiAxLCAiYSI6IDF9fX19fX0sIHsidmFsdWUiOiB7InRleHRzdHJva2UiOiB7InRleHQiOiAidHlwZWQiLCAidHJhbnNmb3JtIjogeyJhZmZpbmUiOiBbMSwgMCwgMCwgMCwgMSwgMCwgNjAsIDMwMCwgMV19LCAidGV4dF9zdHlsZSI6IHsiZm9udF9zaXplIjogMzJ9fX19XX19fQ==")!
    static let inkml = Data(base64Encoded: "PGluayB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMy9JbmtNTCI+PGRlZmluaXRpb25zPjxjb250ZXh0IHhtbDppZD0iYyI+PGlua1NvdXJjZSB4bWw6aWQ9ImkiPjx0cmFjZUZvcm1hdD48Y2hhbm5lbCBuYW1lPSJYIiB0eXBlPSJpbnRlZ2VyIiB1bml0cz0iY20iLz48Y2hhbm5lbCBuYW1lPSJZIiB0eXBlPSJpbnRlZ2VyIiB1bml0cz0iY20iLz48Y2hhbm5lbCBuYW1lPSJGIiB0eXBlPSJpbnRlZ2VyIiBtYXg9IjEwMjQiIHVuaXRzPSJkZXYiLz48L3RyYWNlRm9ybWF0PjxjaGFubmVsUHJvcGVydGllcz48Y2hhbm5lbFByb3BlcnR5IGNoYW5uZWw9IlgiIG5hbWU9InJlc29sdXRpb24iIHZhbHVlPSIxMDAwIiB1bml0cz0iMS9jbSIvPjwvY2hhbm5lbFByb3BlcnRpZXM+PC9pbmtTb3VyY2U+PC9jb250ZXh0PjxicnVzaCB4bWw6aWQ9ImJyMCI+PGJydXNoUHJvcGVydHkgbmFtZT0id2lkdGgiIHZhbHVlPSIwLjA1IiB1bml0cz0iY20iLz48YnJ1c2hQcm9wZXJ0eSBuYW1lPSJjb2xvciIgdmFsdWU9IiNFRDFDMjQiLz48L2JydXNoPjwvZGVmaW5pdGlvbnM+PHRyYWNlIGNvbnRleHRSZWY9IiNjIiBicnVzaFJlZj0iI2JyMCI+MTAwMCAyMDAwIDUxMiwxNTAwIDIxMDAgMTAyNCwyMDAwIDIyMDAgNTEyPC90cmFjZT48dHJhY2UgYnJ1c2hSZWY9IiNicjAiPjMwMDAgMjAwMCA1MTIsJzUnLTMnMCwiMiIxIjA8L3RyYWNlPjwvaW5rPg==")!
    static let sba = Data(base64Encoded: "UEsDBBQAAAAAAAAAIVwaEiAWbQEAAG0BAAAJAAAAbWFpbi5zYm4ybQEAABB2ABMAAAACcAAFAAAAZ3JpZAAQbAAoAAAABHoASwEAAAMwAEMBAAABdwAAAAAAAECPQAFoAAAAAAAA4JVABHMAvwAAAAMwAG8AAAACdHkADAAAAGZvdW50YWluUGVuABJjAP8AAP8AAAAAAXMAAAAAAAAAIEAIcGUAAQF0AAAAAAAAAOA/BHAALQAAAAUwAAwAAAAAAADIQgAAyEIAAAA/BTEADAAAAAAAAEhDAADIQgAAgD8AAAMxAEUAAAACc2hhcGUABwAAAGNpcmNsZQABY3gAAAAAAABAf0ABY3kAAAAAAABAf0ABcgAAAAAAAABZQAFzAAAAAAAAABBAAAAEcQAgAAAAAzAAGAAAAAJpbnNlcnQABwAAAFR5cGVkCgAAAARpAEAAAAADMAA4AAAAEGEAAAAAAAF4AAAAAAAAACRAAXkAAAAAAAAANEABdwAAAAAAAABJQAFoAAAAAAAAAElAAAAAAABQSwMEFAAAAAAAAAAhXCaklQdGAAAARgAAAAsAAABtYWluLnNibjIuMIlQTkcNChoKAAAADUlIRFIAAAABAAAAAQgGAAAAHxXEiQAAAA1JREFUeNpj/M/AUA8ABIUBgISpjCEAAAAASUVORK5CYIJQSwECFAMUAAAAAAAAACFcGhIgFm0BAABtAQAACQAAAAAAAAAAAAAAgAEAAAAAbWFpbi5zYm4yUEsBAhQDFAAAAAAAAAAhXCaklQdGAAAARgAAAAsAAAAAAAAAAAAAAIABlAEAAG1haW4uc2JuMi4wUEsFBgAAAAACAAIAcAAAAAMCAAAAAA==")!
    static let cnote = Data(base64Encoded: "UEsDBBQAAAAAAOgNIV591sgKRgAAAEYAAAANAAAAYmFzZW5vdGUuY2RhdHsibmFtZSI6ICJMZWN0dXJlIDQiLCAic2l6ZSI6IFsxMDUwLCAxNDg1XSwgInBhcGVyT3JUZW1wbGF0ZSI6ICJncmlkIn1QSwMEFAAAAAAA6A0hXvqQM4QMAAAADAAAAAwAAABtYW5pZmVzdC5jbm17ImZvcm1hdCI6Mn1QSwMEFAAAAAAA6A0hXkO/pqMCAAAAAgAAAAcAAAAxLmNwYWdle31QSwMEFAAAAAAA6A0hXkTPvHigAQAAoAEAAAcAAAAwLmNwYWdleyJfZGtEcmF3aW5nIjogWyJDbElTRHcwQUFNaENGUUFBeUVJZEFBQ0FRQklQRFFBQVNFTVZBQUFXUXgwQUFLQkFFZzhOQUFDV1F4VUFBTWhDSFFBQWdFQWFIUTBBQUlCQUVoUU5BQUNBUHhVQUFBQUFIUUFBQUFBbEFBQ0FQeGdCQ2tFU0R3MEFBTWhDRlFBQWxrTWRBQUR3UVJJUERRQUEra01WQUFDV1F4MEFBUEJCR2gwTkFBRHdRUklVRFFBQWdEOFZBQUNBUHgwQUFBQUFKUUFBQUQ4WUd3PT0iXSwgImF0dGFjaG1lbnRzIjogW3sidHlwZSI6ICJpbWFnZSIsICJjZW50ZXIiOiBbMC41LCAwLjVdLCAiYm91bmQiOiBbWzAsIDBdLCBbMC4yLCAwLjFdXSwgInJvdGF0ZWREZWdyZWUiOiAwLCAiaW1hZ2VJbkRhdGEiOiAiaVZCT1J3MEtHZ293TURBd01EQXdNREF3TURBd01EQXdNREF3TURBd01EQXdNREF3TURBd01EQXdNREF3TURBdyJ9XX1QSwECFAMUAAAAAADoDSFefdbICkYAAABGAAAADQAAAAAAAAAAAAAAgAEAAAAAYmFzZW5vdGUuY2RhdFBLAQIUAxQAAAAAAOgNIV76kDOEDAAAAAwAAAAMAAAAAAAAAAAAAACAAXEAAABtYW5pZmVzdC5jbm1QSwECFAMUAAAAAADoDSFeQ7+mowIAAAACAAAABwAAAAAAAAAAAAAAgAGnAAAAMS5jcGFnZVBLAQIUAxQAAAAAAOgNIV5Ez7x4oAEAAKABAAAHAAAAAAAAAAAAAACAAc4AAAAwLmNwYWdlUEsFBgAAAAAEAAQA3wAAAJMCAAAAAA==")!
}

/// Other apps' notes, toolbars, starters: what can be checked without a screen.
@MainActor
final class RoundTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("rt-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    // MARK: other apps' notes
    /// Each is known by its insides, whatever it's called, and becomes a notebook with its ink.
    func testEveryFormatOpens() throws {
        let all: [(Data, ForeignKind, Int)] = [(ForeignFixture.note, .notability, 2), (ForeignFixture.noteful, .noteful, 1), (ForeignFixture.rm, .rm, 1), (ForeignFixture.rmdoc, .remarkable, 1), (ForeignFixture.xopp, .xournal, 1),
                                               (ForeignFixture.excalidraw, .excalidraw, 1), (ForeignFixture.tldr, .tldraw, 1), (ForeignFixture.inkml, .inkml, 1), (ForeignFixture.cnote, .collanote, 2)]
        for (d, kind, pages) in all {
            XCTAssertEqual(ForeignKind.of(d, name: "file"), kind)
            let r = try XCTUnwrap(ForeignImport.one(d, name: "file", in: dir), kind.rawValue)
            let nb = NotebookFile.load(r.url)
            XCTAssertGreaterThanOrEqual(nb.pages.count, pages, kind.rawValue)
            XCTAssertGreaterThan(nb.pages.reduce(0) { $0 + $1.strokes.count }, 0, kind.rawValue)
            XCTAssertTrue(nb.pages.allSatisfy { $0.strokes.allSatisfy { $0.pts.allSatisfy(\.isFinite) } })
        }
        for (d, n) in [(ForeignFixture.rnote, "a.rnote"), (ForeignFixture.sba, "a.sba")] { XCTAssertNotNil(ForeignImport.one(d, name: n, in: dir), n) }
    }
    func testNotabilityKeepsEverything() throws {
        let r = try XCTUnwrap(ForeignImport.one(ForeignFixture.note, name: "Week 3.note", in: dir)), nb = NotebookFile.load(r.url)
        XCTAssertEqual(r.url.deletingPathExtension().lastPathComponent, "Week 3")
        XCTAssertEqual(nb.pages.count, 2)
        XCTAssertEqual(nb.pages[0].strokes.first { $0.color == "#ff0000" }?.tool, "pen")
        XCTAssertEqual(nb.pages[1].strokes.first?.tool, "hl")
        XCTAssertEqual(nb.pages[0].images.first { $0.kind == "text" }?.text, "Hello")
        XCTAssertEqual(nb.pages[1].images.filter { $0.kind == "image" }.count, 1)
    }
    /// Cut short or damaged, a file is refused or comes in with what's left of it: never a crash.
    func testDamagedFilesDoNotCrash() {
        var g = SystemRandomNumberGenerator()
        for (d, n) in [(ForeignFixture.noteful, "a.noteful"), (ForeignFixture.rm, "a.rm"), (ForeignFixture.cnote, "a.cnote"), (ForeignFixture.note, "a.note"), (ForeignFixture.excalidraw, "a.excalidraw")] {
            for _ in 0..<40 {
                var b = [UInt8](d)
                for _ in 0..<6 { b[Int.random(in: 0..<b.count, using: &g)] = UInt8.random(in: 0...255, using: &g) }
                if Bool.random() { b = Array(b.prefix(b.count / 2)) }
                _ = ForeignKind.of(Data(b), name: n)?.read(Data(b))
            }
        }
    }
    func testWhiteInkOnDarkPaperStaysReadable() {
        var n = FNote(), p = FPage(); p.ink = [FInk(pts: [0, 0, 1, 9, 9, 1], color: FColor(1, 1, 1)), FInk(pts: [0, 0, 1, 9, 9, 1], color: FColor(1, 1, 1)), FInk(pts: [0, 0, 1, 9, 9, 1], color: FColor(1, 0, 0))]
        n.pages = [p]; Foreign.readable(&n)
        XCTAssertEqual(n.pages[0].ink.map(\.color.hex), ["#000000", "#000000", "#ff0000"])
    }
    func testImportSummary() {
        var t = ImportAny.Tally(); t.made = 2; t.apps = ["OneNote"]; t.lost = ["equations": 3]
        XCTAssertEqual(t.line, "Imported 2 notebooks from OneNote · left out 3 equations")
    }

    // MARK: new notebooks
    func testNamesCarryOn() {
        XCTAssertEqual(Starter.next(after: ["HW 3", "HW 2", "Lab 09", "Notes Jan 1", "Fall 2026"]), ["HW 4", "Lab 10"])
        XCTAssertEqual(Starter.next(after: ["Lab 01"]), ["Lab 02"])
        XCTAssertEqual(Starter.next(after: ["Statics", "12"]), [])
    }
    func testStarters() {
        for k in Starter.allCases {
            let nb = k.make(name: "ME 317", paper: "eng", h: 1035, booklet: false, count: 3, cover: k == .board ? nil : Starter.cover("band", "#3d8eef"))
            XCTAssertFalse(nb.pages.isEmpty); XCTAssertTrue(nb.index.allSatisfy { nb.pages.indices.contains($0.page) }, k.rawValue)
            if k != .board { XCTAssertEqual(nb.pages[0].paper, "cover:band:#3d8eef"); XCTAssertEqual(nb.pages[0].images.first?.text, "ME 317") }
            for p in nb.pages { for o in p.images { XCTAssertTrue(o.x >= 0 && o.x + o.w <= 800 && o.y + o.h <= p.height, "\(k) \(o.text ?? "")") } }
        }
        XCTAssertEqual(Starter.homework.make(name: "HW", paper: "eng", h: 1035, booklet: false, count: 4, cover: nil).index.map(\.label), ["Problem 1", "Problem 2", "Problem 3", "Problem 4"])
    }
    func testCoverFollowsTheName() {
        var nb = Starter.blank.make(name: "Old", paper: "grid", h: 1035, booklet: false, count: 1, cover: Starter.cover("plain", "#ff5a4f"))
        XCTAssertTrue(Starter.renamed(&nb, from: "Old", to: "New")); XCTAssertEqual(nb.pages[0].images[0].text, "New")
        XCTAssertFalse(Starter.renamed(&nb, from: "Old", to: "Newer"))
    }

    // MARK: toolbars, battery, recordings
    func testToolbarsNeverOverlapOrLeave() {
        let bar = GridRect(x: 0, y: 2, w: 1, h: 8), other = GridRect(x: 1, y: 2, w: 1, h: 6)
        XCTAssertNil([bar].first { BarPlan.overlap($0, other) })
        for x in -3...20 { for y in -3...20 {
            guard let r = BarPlan.nearest(GridRect(x: x, y: y, w: 1, h: 8), cols: 14, rows: 18, taken: [other]) else { continue }
            XCTAssertTrue(r.x >= 0 && r.y >= 0 && r.x + r.w <= 14 && r.y + r.h <= 18); XCTAssertFalse(BarPlan.overlap(r, other))
        } }
    }
    func testBatteryDrain() {
        let t = Date()
        XCTAssertEqual(try XCTUnwrap(BatteryWatch.drain([(t.addingTimeInterval(-3600), 0.9), (t, 0.8)])), 10, accuracy: 0.1)
        XCTAssertNil(BatteryWatch.drain([(t.addingTimeInterval(-300), 0.9), (t, 0.8)]))
    }
    func testWordsAndWaveform() {
        var c = AudioClip(file: "a", start: 0, name: "L"); c.text = "0:09  one\n1:02:03  two\nbroken"
        XCTAssertEqual(c.lines.map(\.s), [9, 3723]); XCTAssertEqual(c.lines.map(\.t), ["one", "two"])
        XCTAssertEqual(AudioClip.squeeze([1, 9, 2, 3], to: 2), [9, 3]); XCTAssertEqual(AudioClip.squeeze([1], to: 5), [1])
    }
}
