package main

import (
	"fmt"
	"math"
	"time"
)

type rect struct{ x, y, width, height int32 }

func (r rect) valid() bool {
	return r.width > 0 && r.height > 0 && r.x <= math.MaxInt32-r.width && r.y <= math.MaxInt32-r.height
}

func snap(work, window rect, action uint32) (rect, bool) {
	if !work.valid() || !window.valid() {
		return rect{}, false
	}
	w, h := work.width, work.height
	half, mid := w/2, h/2
	third, two := w/3, int32(int64(w)*2/3)
	var x, y int32
	right, bottom := w, h
	switch action {
	case 1:
		right = half
	case 2:
		x = half
	case 3:
		bottom = mid
	case 4:
		y = mid
	case 5:
		right, bottom = half, mid
	case 6:
		x, bottom = half, mid
	case 7:
		y, right = mid, half
	case 8:
		x, y = half, mid
	case 9:
		right = third
	case 10:
		x, right = third, two
	case 11:
		x = two
	case 12:
		right = two
	case 13:
		x = third
	case 14:
	case 15:
		width, height := min(w, window.width), min(h, window.height)
		x, y = (w-width)/2, (h-height)/2
		right, bottom = x+width, y+height
	default:
		return rect{}, false
	}
	r := rect{work.x + x, work.y + y, right - x, bottom - y}
	return r, r.valid()
}

func main() {
	fmt.Println("ready")
	var n uint32
	if _, err := fmt.Scan(&n); err != nil {
		panic(err)
	}
	var sum int64
	start := time.Now()
	for i := uint32(0); i < n; i++ {
		work := rect{(int32(i/17)%3 - 1) * 2560, -37, 1512 + int32(i%1049), 943 + int32(i%471)}
		window := rect{180, 40, 720 + int32(i%950), 820 + int32(i%201)}
		r, ok := snap(work, window, i%15+1)
		if !ok {
			panic("invalid geometry")
		}
		sum += int64(r.x + r.y*3 + r.width*5 + r.height*7)
	}
	ns := time.Since(start).Nanoseconds()
	fmt.Println(sum, ns)
}
