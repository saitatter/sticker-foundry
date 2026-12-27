from foundry.images import sample_animation
from foundry.schemas import MediaOptions


def test_trim_ending_just_after_a_frame_step_keeps_its_length():
    options = MediaOptions(animatedTrimStart=0, animatedTrimEnd=2.537, animatedFrameRate=15)

    samples = sample_animation([33] * 163, options)

    assert min(duration for _, duration in samples) >= 8
    assert sum(duration for _, duration in samples) == 2537
