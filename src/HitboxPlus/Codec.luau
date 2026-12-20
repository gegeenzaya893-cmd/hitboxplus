--!strict
--!native
-- Compact binary packets (buffer). Small packets = less bandwidth = less lag.
--
-- Upload    (client -> server): f64 time | f32 x,y,z | i16 rx,ry,rz                 = 26 bytes
-- Broadcast (server -> client): f64 baseTime, then per entity:
--     u16 id | i16 timeOffset (0.1 ms) | f32 x,y,z | i16 rx,ry,rz                    = 22 bytes
-- UnreliableRemoteEvent drops payloads > 1000 bytes, so broadcasts are chunked (max 778 B).

local Codec = {}

Codec.UPLOAD_SIZE = 26
Codec.HEADER_SIZE = 8
Codec.ENTITY_SIZE = 22
Codec.MAX_PER_PACKET = 35 -- 8 + 35 * 22 = 778 bytes

-- priority/version are used by the server scheduler, not encoded
export type Entry = { id: number, time: number, cf: CFrame, priority: number, version: number }

local PI = math.pi
local ANGLE_SCALE = 32767 / PI
local INV_ANGLE_SCALE = PI / 32767
local TIME_SCALE = 10000 -- 0.1 ms units, i16 => +-3.27 s
local MAX_COORD = 1e6

local function packAngle(a: number): number
	return math.clamp(math.round(a * ANGLE_SCALE), -32767, 32767)
end

local function finite(n: number): boolean
	return n == n and math.abs(n) <= MAX_COORD
end

local function writeCFrame(b: buffer, o: number, cf: CFrame)
	local p = cf.Position
	buffer.writef32(b, o, p.X)
	buffer.writef32(b, o + 4, p.Y)
	buffer.writef32(b, o + 8, p.Z)
	local rx, ry, rz = cf:ToEulerAnglesYXZ()
	buffer.writei16(b, o + 12, packAngle(rx))
	buffer.writei16(b, o + 14, packAngle(ry))
	buffer.writei16(b, o + 16, packAngle(rz))
end

-- caller guarantees o + 18 <= buffer.len(b)
local function readCFrame(b: buffer, o: number): CFrame?
	local x = buffer.readf32(b, o)
	local y = buffer.readf32(b, o + 4)
	local z = buffer.readf32(b, o + 8)
	if not (finite(x) and finite(y) and finite(z)) then
		return nil -- NaN / inf / absurd values (exploit protection)
	end
	local rx = buffer.readi16(b, o + 12) * INV_ANGLE_SCALE
	local ry = buffer.readi16(b, o + 14) * INV_ANGLE_SCALE
	local rz = buffer.readi16(b, o + 16) * INV_ANGLE_SCALE
	return CFrame.new(x, y, z) * CFrame.fromEulerAnglesYXZ(rx, ry, rz)
end

function Codec.EncodeUpload(time: number, cf: CFrame): buffer
	local b = buffer.create(Codec.UPLOAD_SIZE)
	buffer.writef64(b, 0, time)
	writeCFrame(b, 8, cf)
	return b
end

-- Untrusted input from a client: exact length check before any read.
function Codec.DecodeUpload(b: unknown): (number?, CFrame?)
	if typeof(b) ~= "buffer" or buffer.len(b :: buffer) ~= Codec.UPLOAD_SIZE then
		return nil, nil
	end
	local data = b :: buffer
	local t = buffer.readf64(data, 0)
	if t ~= t or math.abs(t) == math.huge then
		return nil, nil
	end
	return t, readCFrame(data, 8)
end

function Codec.EncodeBroadcast(baseTime: number, entries: { Entry }, from: number, to: number): buffer
	local count = to - from + 1
	local b = buffer.create(Codec.HEADER_SIZE + count * Codec.ENTITY_SIZE)
	buffer.writef64(b, 0, baseTime)
	local o = Codec.HEADER_SIZE
	for i = from, to do
		local e = entries[i]
		buffer.writeu16(b, o, e.id)
		buffer.writei16(b, o + 2, math.clamp(math.round((e.time - baseTime) * TIME_SCALE), -32768, 32767))
		writeCFrame(b, o + 4, e.cf)
		o += Codec.ENTITY_SIZE
	end
	return b
end

-- Calls onEntity(id, time, cf) for every valid entity in the packet.
function Codec.DecodeBroadcast(b: unknown, onEntity: (number, number, CFrame) -> ())
	if typeof(b) ~= "buffer" then
		return
	end
	local data = b :: buffer
	local len = buffer.len(data)
	if len < Codec.HEADER_SIZE or (len - Codec.HEADER_SIZE) % Codec.ENTITY_SIZE ~= 0 then
		return
	end
	local baseTime = buffer.readf64(data, 0)
	if baseTime ~= baseTime then
		return
	end
	local o = Codec.HEADER_SIZE
	while o + Codec.ENTITY_SIZE <= len do
		local id = buffer.readu16(data, o)
		local t = baseTime + buffer.readi16(data, o + 2) / TIME_SCALE
		local cf = readCFrame(data, o + 4)
		if cf then
			onEntity(id, t, cf)
		end
		o += Codec.ENTITY_SIZE
	end
end

return table.freeze(Codec)
