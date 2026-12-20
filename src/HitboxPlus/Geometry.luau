--!strict
--!native
-- Pure-math overlap tests. No parts are created, so a query costs microseconds.

local Geometry = {}

local abs = math.abs

-- projected half-length of box (axes x,y,z with half sizes hx,hy,hz) onto axis n
local function radius(n: Vector3, x: Vector3, y: Vector3, z: Vector3, hx: number, hy: number, hz: number): number
	return hx * abs(x:Dot(n)) + hy * abs(y:Dot(n)) + hz * abs(z:Dot(n))
end

-- Oriented box vs oriented box (Separating Axis Theorem, 15 axes).
function Geometry.BoxBox(cfA: CFrame, sizeA: Vector3, cfB: CFrame, sizeB: Vector3): boolean
	local ax, ay, az = cfA.XVector, cfA.YVector, cfA.ZVector
	local bx, by, bz = cfB.XVector, cfB.YVector, cfB.ZVector
	local ahx, ahy, ahz = sizeA.X * 0.5, sizeA.Y * 0.5, sizeA.Z * 0.5
	local bhx, bhy, bhz = sizeB.X * 0.5, sizeB.Y * 0.5, sizeB.Z * 0.5
	local d = cfB.Position - cfA.Position

	local function separated(n: Vector3): boolean
		if n:Dot(n) < 1e-10 then
			return false -- parallel edges give a zero axis; skip it
		end
		return abs(d:Dot(n)) > radius(n, ax, ay, az, ahx, ahy, ahz) + radius(n, bx, by, bz, bhx, bhy, bhz)
	end

	if separated(ax) or separated(ay) or separated(az) then
		return false
	end
	if separated(bx) or separated(by) or separated(bz) then
		return false
	end
	if separated(ax:Cross(bx)) or separated(ax:Cross(by)) or separated(ax:Cross(bz)) then
		return false
	end
	if separated(ay:Cross(bx)) or separated(ay:Cross(by)) or separated(ay:Cross(bz)) then
		return false
	end
	if separated(az:Cross(bx)) or separated(az:Cross(by)) or separated(az:Cross(bz)) then
		return false
	end
	return true
end

-- Sphere vs oriented box.
function Geometry.SphereBox(center: Vector3, r: number, cf: CFrame, size: Vector3): boolean
	local p = cf:PointToObjectSpace(center)
	local hx, hy, hz = size.X * 0.5, size.Y * 0.5, size.Z * 0.5
	local dx = p.X - math.clamp(p.X, -hx, hx)
	local dy = p.Y - math.clamp(p.Y, -hy, hy)
	local dz = p.Z - math.clamp(p.Z, -hz, hz)
	return dx * dx + dy * dy + dz * dz <= r * r
end

return table.freeze(Geometry)
