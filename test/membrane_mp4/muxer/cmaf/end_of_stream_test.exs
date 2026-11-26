defmodule Membrane.MP4.Muxer.CMAF.EndOfStreamTest do
  use ExUnit.Case, async: true

  import Membrane.ChildrenSpec
  import Membrane.Testing.Assertions

  alias Membrane.MP4.Container
  alias Membrane.MP4.Muxer.CMAF
  alias Membrane.{Buffer, Pad, Testing, Time}

  require Pad

  for count <- [0, 1] do
    test "audio/video EOS preserves #{count} video buffers" do
      count = unquote(count)
      video = Enum.take(samples(), count)

      spec = [
        child(:audio, %Membrane.File.Source{location: "test/fixtures/in_audio.aac"})
        |> child(:aac, %Membrane.AAC.Parser{out_encapsulation: :none, output_config: :esds})
        |> via_in(Pad.ref(:input, :audio))
        |> child(:muxer, CMAF)
        |> child(:sink, Testing.Sink),
        child(:video, %Testing.Source{stream_format: video_format(), output: video})
        |> via_in(Pad.ref(:input, :video))
        |> get_child(:muxer)
      ]

      pipeline = Testing.Pipeline.start_link_supervised!(spec: spec)
      assert_sink_buffer(pipeline, :sink, %Buffer{payload: payload})
      assert byte_size(payload) > 0
      assert_end_of_stream(pipeline, :sink)
      :ok = Testing.Pipeline.terminate(pipeline)
    end
  end

  test "EOS emits every pending video sample in input order" do
    {ctx, state} = pending_video()
    {actions, _state} = CMAF.handle_end_of_stream(Pad.ref(:input, :video), ctx, state)
    assert_payloads(actions)
  end

  test "graceful terminate emits every pending sample before EOS and termination" do
    {ctx, state} = pending_video()
    {actions, _state} = CMAF.handle_terminate_request(ctx, state)
    assert_payloads(actions)
    assert List.last(actions) == {:terminate, :normal}
    assert Enum.find_index(actions, &match?({:buffer, _}, &1)) <
             Enum.find_index(actions, &match?({:end_of_stream, _}, &1))
  end

  test "removing a live muxer flushes its buffered segment to the downstream sink" do
    generate = fn
      :pending, _size ->
        {[buffer: {:output, samples()}, event: {:output, %Membrane.Event.Discontinuity{}}], :sent}
      :sent, _size ->
        {[], :sent}
    end

    spec =
      child(:video, %Testing.Source{stream_format: video_format(), output: {:pending, generate}})
      |> child(:muxer, %CMAF{segment_min_duration: Time.seconds(2)})
      |> child(:sink, Testing.Sink)

    pipeline = Testing.Pipeline.start_link_supervised!(spec: spec)
    assert_sink_event(pipeline, :sink, %Membrane.Event.Discontinuity{})
    Testing.Pipeline.execute_actions(pipeline, remove_children: :muxer)
    assert_sink_buffer(pipeline, :sink, buffer)
    assert_payloads([buffer: {:output, buffer}])
    assert_end_of_stream(pipeline, :sink)
    :ok = Testing.Pipeline.terminate(pipeline)
  end

  defp pending_video do
    input = Pad.ref(:input, :video)
    output = Pad.ref(:output, :video)
    ctx = %{
      pads: %{
        input => %{direction: :input, stream_format: nil, end_of_stream?: false},
        output => %{direction: :output, options: %{tracks: :all}, stream_format: nil, end_of_stream?: false}
      }
    }

    {[], state} = CMAF.handle_init(ctx, %CMAF{segment_min_duration: Time.seconds(2)})
    {[], state} = CMAF.handle_pad_added(input, ctx, state)
    {_demands, state} = CMAF.handle_playing(ctx, state)
    {_actions, state} = CMAF.handle_stream_format(input, video_format(), ctx, state)
    ctx = put_in(ctx, [:pads, input, :stream_format], video_format())

    state = Enum.reduce(samples(), state, fn sample, state ->
      {_actions, state} = CMAF.handle_buffer(input, sample, ctx, state)
      state
    end)

    {ctx, state}
  end

  defp assert_payloads(actions) do
    payloads = for {:buffer, {_pad, buffer}} <- actions, do: buffer.payload
    boxes = payloads |> IO.iodata_to_binary() |> Container.parse!() |> elem(0)
    assert boxes[:mdat].content == Enum.map_join(samples(), & &1.payload)
  end

  defp samples do
    for index <- 0..4 do
      %Buffer{payload: <<index>>, pts: Time.seconds(index), dts: Time.seconds(index),
        metadata: %{h264: %{key_frame?: index == 0}}}
    end
  end

  defp video_format do
    %Membrane.H264{stream_structure: {:avc1, <<1, 100, 0, 30, 255, 225, 0, 0, 1, 0, 0>>},
      alignment: :au, width: 320, height: 240}
  end
end
