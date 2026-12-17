import { useRef } from 'react'
import { Slider as SliderPrimitive } from '@base-ui/react/slider'
import { cn } from 'cn'

/* Owner order 7, 2026-12-16: a vertical swipe on a slider used to drag the thumb
   instead of being ignored. The gesture is judged from the first few pixels of
   the movement: once it is clearly vertical, the value stops following the
   pointer and the row never moves. The first horizontal pixels of a gesture that
   starts sideways keep the normal drag. */
const VERTICAL_PX = 8

function Slider({
  className,
  defaultValue,
  value,
  min = 0,
  max = 100,
  onValueChange,
  ...props
}: SliderPrimitive.Root.Props) {
  const start = useRef<{ x: number; y: number } | null>(null)
  const vertical = useRef(false)
  const _values = Array.isArray(value)
    ? value
    : Array.isArray(defaultValue)
      ? defaultValue
      : [min, max]

  return (
    <SliderPrimitive.Root
      className={cn('data-horizontal:w-full data-vertical:h-full', className)}
      data-slot="slider"
      defaultValue={defaultValue}
      value={value}
      min={min}
      max={max}
      thumbAlignment="edge"
      onPointerDownCapture={(e) => {
        start.current = { x: e.clientX, y: e.clientY }
        vertical.current = false
      }}
      onPointerMoveCapture={(e) => {
        const s = start.current
        if (!s) return
        const dx = Math.abs(e.clientX - s.x)
        const dy = Math.abs(e.clientY - s.y)
        if (dy > VERTICAL_PX && dy > dx) vertical.current = true
      }}
      onPointerUpCapture={() => {
        start.current = null
      }}
      onPointerCancelCapture={() => {
        start.current = null
      }}
      onValueChange={(v, details) => {
        if (vertical.current) return
        onValueChange?.(v, details)
      }}
      {...props}
    >
      <SliderPrimitive.Control className="relative flex min-h-12 w-full touch-none items-center select-none data-disabled:opacity-50 data-vertical:h-full data-vertical:min-h-40 data-vertical:w-auto data-vertical:flex-col">
        <SliderPrimitive.Track
          data-slot="slider-track"
          className="relative grow overflow-hidden rounded-full bg-muted select-none data-horizontal:h-1 data-horizontal:w-full data-vertical:h-full data-vertical:w-1"
        >
          <SliderPrimitive.Indicator
            data-slot="slider-range"
            className="bg-primary select-none data-horizontal:h-full data-vertical:w-full"
          />
        </SliderPrimitive.Track>
        {Array.from({ length: _values.length }, (_, index) => (
          <SliderPrimitive.Thumb
            data-slot="slider-thumb"
            key={index}
            className="relative block size-5 shrink-0 rounded-full border-2 border-primary bg-primary ring-ring/50 transition-[color,box-shadow] select-none after:absolute after:-inset-3.5 hover:ring-3 focus-visible:ring-3 focus-visible:outline-hidden active:ring-3 disabled:pointer-events-none disabled:opacity-50"
          />
        ))}
      </SliderPrimitive.Control>
    </SliderPrimitive.Root>
  )
}

export { Slider }
