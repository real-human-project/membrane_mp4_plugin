defmodule Membrane.MP4.FixtureTimestampOffset do
  use Membrane.Filter

  alias Membrane.{Buffer, Time}

  def_input_pad :input, flow_control: :auto, accepted_format: _any
  def_output_pad :output, flow_control: :auto, accepted_format: _any

  @impl true
  def handle_buffer(:input, buffer, _ctx, state) do
    use Numbers, overload_operators: true

    buffer = %Buffer{
      buffer
      | pts: buffer.pts + Time.milliseconds(500),
        dts: Buffer.get_dts_or_pts(buffer) + Time.milliseconds(500)
    }

    {[buffer: {:output, buffer}], state}
  end
end
