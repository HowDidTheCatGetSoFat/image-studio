"""Warm-model generation driver for MLXBits Image Studio.

Runs inside the mflux tool venv (interpreter discovered from the
mflux-generate-flux2 shim's shebang) and keeps one model resident between
jobs so back-to-back generations skip the model load. Supports the flux2,
krea2, ideogram4, z_image, mage_flow, qwen, and fibo families (one warm model
at a time, fingerprint-keyed), including their edit and ControlNet variants.
FIBO runs its companion VLM in here as well, resident alongside the model, so
plain-text prompts and plain-language edit instructions stay warm too.

Protocol: newline-delimited JSON. Requests on stdin (hello, generate, cancel,
unload, ping, quit); events on the *original* stdout (ready, loading, loaded,
progress, image, done, error, unloaded, pong, fatal). fd 1 is re-pointed at
stderr at startup so mflux's own prints and progress bars can never corrupt
the protocol stream — the app shows stderr in the job log instead.
"""

import gc
import json
import os
import queue
import sys
import threading
import time
from collections import OrderedDict

# Protocol stream = a private dup of the original stdout. Everything else that
# writes to fd 1 (mflux prints, HF download bars) lands on stderr instead.
_protocol = os.fdopen(os.dup(1), "w", buffering=1)
os.dup2(2, 1)
sys.stdout = sys.stderr

_emit_lock = threading.Lock()
_cancel = threading.Event()
_requests: "queue.Queue[dict]" = queue.Queue()

# Id of the in-flight generate, or None between jobs. A cancel is honoured only
# when it names the running job, so one arriving just after its job finished
# can't abort the next one off the queue.
_state_lock = threading.Lock()
_current_id = None

EMBED_CACHE_LIMIT = 8


def emit(obj):
    with _emit_lock:
        try:
            _protocol.write(json.dumps(obj) + "\n")
            _protocol.flush()
        except (BrokenPipeError, ValueError):
            os._exit(0)  # parent is gone


class WarmModel:
    """A resident model plus the machinery that makes text-encoder eviction
    safe. flux2 gets a driver-side embedding cache (its encoder has none);
    krea2 relies on its native prompt_cache with a reload-on-miss wrapper.
    ideogram4's encoder config is weight-layout-dependent, so its TE is never
    evicted (its native prompt_cache still skips re-encodes)."""

    def __init__(self, model, fingerprint, family, model_path):
        self.model = model
        self.fingerprint = fingerprint
        self.family = family
        self.model_path = model_path
        self.embed_cache = OrderedDict()
        if family == "flux2":
            self._orig_encode = model._encode_prompt_pair
            model._encode_prompt_pair = self._flux2_cached_encode
        elif family == "krea2":
            self._orig_encode = model._encode_prompts
            model._encode_prompts = self._krea2_ensured_encode

    def _flux2_cached_encode(self, *, prompt, negative_prompt, guidance):
        import mlx.core as mx

        key = (prompt, negative_prompt if (guidance or 0) > 1.0 else None)
        hit = self.embed_cache.get(key)
        if hit is not None:
            self.embed_cache.move_to_end(key)
            return hit
        self.ensure_text_encoder()
        result = self._orig_encode(prompt=prompt, negative_prompt=negative_prompt, guidance=guidance)
        mx.eval(*[r for r in result if r is not None])
        self.embed_cache[key] = result
        while len(self.embed_cache) > EMBED_CACHE_LIMIT:
            self.embed_cache.popitem(last=False)
        return result

    def _krea2_ensured_encode(self, *, prompt, negative_prompt, guidance):
        """Krea2's encoder checks its prompt_cache before touching the text
        encoder, so cached prompts survive eviction for free; a cache miss
        with the encoder gone fails, and we reload + retry."""
        try:
            return self._orig_encode(prompt=prompt, negative_prompt=negative_prompt, guidance=guidance)
        except Exception:
            if self.model.text_encoder is not None:
                raise
            self.ensure_text_encoder()
            return self._orig_encode(prompt=prompt, negative_prompt=negative_prompt, guidance=guidance)

    def _te_definition_and_encoder(self):
        if self.family == "flux2":
            from mflux.models.flux2.model.flux2_text_encoder.qwen3_text_encoder import Qwen3TextEncoder
            from mflux.models.flux2.weights.flux2_weight_definition import Flux2KleinWeightDefinition

            return Flux2KleinWeightDefinition, Qwen3TextEncoder(**self.model.model_config.text_encoder_overrides)
        if self.family == "krea2":
            from mflux.models.krea2.model.krea2_text_encoder.text_encoder import Krea2TextEncoder
            from mflux.models.krea2.weights.krea2_weight_definition import Krea2WeightDefinition

            return Krea2WeightDefinition, Krea2TextEncoder()
        raise RuntimeError(f"text-encoder reload unsupported for family {self.family}")

    def ensure_text_encoder(self):
        """Reloads just the text_encoder component after an eviction."""
        if getattr(self.model, "text_encoder", None) is not None:
            return
        emit({"event": "loading", "component": "text_encoder"})
        from mflux.models.common.resolution.path_resolution import PathResolution
        from mflux.models.common.weights.loading.loaded_weights import LoadedWeights, MetaData
        from mflux.models.common.weights.loading.weight_applier import WeightApplier
        from mflux.models.common.weights.loading.weight_loader import WeightLoader

        definition, encoder = self._te_definition_and_encoder()
        component = next(c for c in definition.get_components() if c.name == "text_encoder")
        root = PathResolution.resolve(path=self.model_path, patterns=definition.get_download_patterns())
        raw, q_level, version = WeightLoader._load_component(root, component)
        loaded = LoadedWeights(
            components={"text_encoder": raw},
            meta_data=MetaData(quantization_level=q_level, mflux_version=version),
        )
        WeightApplier.apply_and_quantize_single(
            weights=loaded,
            model=encoder,
            component=component,
            quantize_arg=self.model.bits,
            quantization_predicate=definition.quantization_predicate,
        )
        self.model.text_encoder = encoder

    def evict_text_encoder(self):
        import mlx.core as mx

        if self.family in ("ideogram4", "z_image", "qwen", "fibo", "mage_flow"):
            return  # no encode wrapper / reload path wired — keep the TE resident
        if getattr(self.model, "text_encoder", None) is None:
            return
        self.model.text_encoder = None
        gc.collect()
        mx.clear_cache()


class _ProgressEmitter:
    """Per-step progress events; also the cancellation point — raising from the
    in-loop callback aborts the denoise without killing the warm process.

    The before/after-loop callbacks bracket the denoise loop, which is the only
    stretch where the cancel flag can be observed. The app uses them to decide
    whether Cancel can be cooperative (model survives) or has to be a SIGTERM:
    prompt encode runs strictly before `before_loop` and VAE decode strictly
    after `after_loop`, and neither can be interrupted."""

    def __init__(self, total_steps):
        self.total_steps = total_steps

    def call_before_loop(self, **kwargs):
        emit({"event": "phase", "phase": "denoise"})

    def call_after_loop(self, **kwargs):
        emit({"event": "phase", "phase": "decode"})

    def call_in_loop(self, t, seed, prompt, latents, config, time_steps):
        import mlx.core as mx

        # The in-loop callback fires before the generation loop's own
        # mx.eval — force the step's compute here so "step N" means N steps
        # actually finished (matches the CLI path's tqdm-derived counter).
        mx.eval(latents)
        emit({"event": "progress", "seed": seed, "step": t + 1, "total": config.num_inference_steps})
        if _cancel.is_set():
            from mflux.utils.exceptions import StopImageGenerationException

            raise StopImageGenerationException("cancelled by app")


_warm = None  # the single WarmModel, or None


def _memory_gb():
    import mlx.core as mx

    return round(mx.get_active_memory() / 1e9, 2)


def _unload(reason):
    global _warm
    if _warm is None:
        return
    import mlx.core as mx

    # Remove the instance-level encode wrapper so no cycle keeps the model
    # (and its weights) alive after we drop our reference.
    if _warm.family == "flux2":
        _warm.model._encode_prompt_pair = _warm._orig_encode
    elif _warm.family == "krea2":
        _warm.model._encode_prompts = _warm._orig_encode
    # Drop the resident FIBO-VLM (loaded only for plain-text FIBO prompts) so its
    # ~8 GB is freed along with the model.
    if getattr(_warm, "fibo_vlm", None) is not None:
        _warm.fibo_vlm = None
    _warm = None
    gc.collect()
    mx.clear_cache()
    emit({"event": "unloaded", "reason": reason})


def _construct_model(req):
    """Mirrors each family CLI's model construction, including the parser's
    builtin-name vs model-path split."""
    family = req.get("family", "flux2")
    kwargs = {
        "quantize": req.get("quantize"),
        "lora_paths": req.get("lora_paths") or None,
        "lora_scales": req.get("lora_scales") or None,
    }
    from mflux.models.common.config import ModelConfig

    if family == "flux2":
        config = ModelConfig.from_name(model_name=req["model"])
        if req.get("edit_image_paths"):
            from mflux.models.flux2.variants.edit.flux2_klein_edit import Flux2KleinEdit

            return Flux2KleinEdit(model_config=config, **kwargs)
        from mflux.models.flux2.variants import Flux2Klein

        return Flux2Klein(model_config=config, **kwargs)
    if family == "krea2":
        if req.get("controls"):
            # Krea2Depth takes the checkpoint and the merge strength at CONSTRUCTION,
            # so a strength change reloads — the app's fingerprint covers the variant
            # but not the value, which is the honest trade for keeping it resident.
            from mflux.models.krea2.variants.controlnet.krea2_depth import Krea2Depth

            return Krea2Depth(
                model_config=ModelConfig.krea2(),
                controlnet_path=req["controlnet_path"],
                controlnet_strength=req.get("controlnet_strength", 1.0),
                model_path=req["model"],
                **kwargs,
            )
        from mflux.models.krea2.variants.txt2img.krea2 import Krea2

        # The app always sends a repo ID or saved-weights path here.
        return Krea2(model_config=ModelConfig.krea2(), model_path=req["model"], **kwargs)
    if family == "ideogram4":
        from mflux.models.ideogram4.variants.txt2img.ideogram4 import Ideogram4
        from mflux.models.ideogram4.weights.ideogram4_weight_definition import Ideogram4WeightDefinition

        if Ideogram4WeightDefinition.is_builtin_name(req["model"]):
            return Ideogram4(model_config=ModelConfig.from_name(req["model"]), model_path=None, **kwargs)
        return Ideogram4(model_config=ModelConfig.ideogram4_fp8(), model_path=req["model"], **kwargs)
    if family == "z_image":
        # Turbo vs base is selected from the app's model_variant_raw; the app always
        # sends a repo ID or saved-weights path as the model.
        variant = req.get("model_variant_raw", "z-image-turbo")
        if req.get("controls"):
            # A different class and a different checkpoint alias, so the app's
            # fingerprint distinguishes it and this never reuses a plain t2i model.
            from mflux.models.z_image.variants.controlnet.z_image_turbo_controlnet import (
                ZImageTurboControlnet,
            )

            return ZImageTurboControlnet(
                model_config=ModelConfig.z_image_turbo_controlnet_union_2_1(),
                model_path=req["model"],
                **kwargs,
            )
        from mflux.models.z_image.variants.z_image import ZImage

        config = ModelConfig.z_image_turbo() if "turbo" in variant else ModelConfig.z_image()
        return ZImage(model_config=config, model_path=req["model"], **kwargs)
    if family == "mage_flow":
        from mflux.models.mage_flow import MageFlow

        # Mage Flow selects base / RL / Turbo from model_variant_raw and does not
        # accept LoRA, so it is built with config + path + quantize only.
        variant = req.get("model_variant_raw", "mage-flow-turbo")
        # The edit checkpoints are their own configs. Matching on "turbo"/"base" alone
        # would send "mage-flow-edit-turbo" to the txt2img turbo config, so the edit
        # family is resolved first.
        if "edit" in variant:
            if "turbo" in variant:
                config = ModelConfig.mage_flow_edit_turbo()
            elif "base" in variant:
                config = ModelConfig.mage_flow_edit_base()
            else:
                config = ModelConfig.mage_flow_edit()
            from mflux.models.mage_flow.variants.edit.mage_flow_edit import MageFlowEdit

            return MageFlowEdit(model_config=config, model_path=req["model"], quantize=req.get("quantize"))
        if "turbo" in variant:
            config = ModelConfig.mage_flow_turbo()
        elif "base" in variant:
            config = ModelConfig.mage_flow_base()
        else:
            config = ModelConfig.mage_flow()
        return MageFlow(model_config=config, model_path=req["model"], quantize=req.get("quantize"))
    if family == "qwen":
        # The app always sends a repo ID or saved-weights path as the model.
        if _is_edit_variant(req):
            from mflux.models.qwen.variants.edit.qwen_image_edit import QwenImageEdit

            return QwenImageEdit(
                model_config=ModelConfig.qwen_image_edit(), model_path=req["model"], **kwargs
            )
        from mflux.models.qwen.variants.txt2img.qwen_image import QwenImage

        return QwenImage(model_config=ModelConfig.qwen_image(), model_path=req["model"], **kwargs)
    if family == "fibo":
        # FIBO takes no LoRA. Base vs Lite vs the edit checkpoints from
        # model_variant_raw. The edit variants are their own class and configs, so
        # they are resolved first — "fibo-edit-rmbg" must not fall through to base.
        variant = req.get("model_variant_raw", "fibo")
        if "edit" in variant:
            from mflux.models.fibo.variants.edit.fibo_edit import FIBOEdit

            config = ModelConfig.fibo_edit_rmbg() if "rmbg" in variant else ModelConfig.fibo_edit()
            return FIBOEdit(model_config=config, model_path=req["model"], quantize=req.get("quantize"))
        from mflux.models.fibo.variants.txt2img.fibo import FIBO

        config = ModelConfig.fibo_lite() if "lite" in variant else ModelConfig.fibo()
        return FIBO(model_config=config, model_path=req["model"], quantize=req.get("quantize"))
    raise RuntimeError(f"unknown family: {family}")


def _latent_creator(family):
    if family == "krea2":
        from mflux.models.krea2.latent_creator import Krea2LatentCreator

        return Krea2LatentCreator
    if family == "ideogram4":
        from mflux.models.ideogram4.latent_creator import Ideogram4LatentCreator

        return Ideogram4LatentCreator
    if family == "z_image":
        from mflux.models.z_image.latent_creator import ZImageLatentCreator

        return ZImageLatentCreator
    if family == "mage_flow":
        from mflux.models.mage_flow.latent_creator import MageFlowLatentCreator

        return MageFlowLatentCreator
    if family == "qwen":
        from mflux.models.qwen.latent_creator.qwen_latent_creator import QwenLatentCreator

        return QwenLatentCreator
    if family == "fibo":
        from mflux.models.fibo.latent_creator.fibo_latent_creator import FiboLatentCreator

        return FiboLatentCreator
    from mflux.models.flux2.latent_creator.flux2_latent_creator import Flux2LatentCreator

    return Flux2LatentCreator


def _load_model(req):
    global _warm
    import mlx.core as mx

    fingerprint = req["fingerprint"]
    if _warm is not None and _warm.fingerprint != fingerprint:
        _unload("refingerprint")
    if _warm is not None:
        return _warm

    emit({"event": "loading", "component": "model"})
    started = time.monotonic()
    model = _construct_model(req)
    mx.eval(model.parameters())
    _warm = WarmModel(
        model=model,
        fingerprint=fingerprint,
        family=req.get("family", "flux2"),
        model_path=req["model"],
    )
    emit({
        "event": "loaded",
        "fingerprint": fingerprint,
        "seconds": round(time.monotonic() - started, 2),
        "memory_gb": _memory_gb(),
    })
    return _warm


# Arguments only our mflux fork's generate_image accepts. Published mflux raises on an
# unexpected keyword rather than ignoring it, so these are passed only when asked for,
# and dropped with a visible note if the installed backend has no parameter for them.
FORK_ONLY_KWARGS = ("cfg_end", "sigma_schedule", "max_size", "renormalization")


def _optional(req, key):
    """The kwarg as a dict when the request carries a value, otherwise nothing."""
    value = req.get(key)
    return {key: value} if value is not None else {}


def _drop_unsupported(model, kwargs):
    """Removes fork-only arguments this backend's model has no parameter for. Says so on
    stderr, which the app shows in the job log: the option was requested and did not
    happen, and finding that out from the picture would be worse."""
    import inspect

    present = [k for k in FORK_ONLY_KWARGS if k in kwargs]
    if not present:
        return kwargs
    try:
        accepted = inspect.signature(model.generate_image).parameters
    except (TypeError, ValueError):
        return kwargs
    for key in present:
        if key not in accepted:
            del kwargs[key]
            print(
                f"[driver] this mflux install has no '{key}' argument, so that setting "
                f"was not applied to this run.",
                file=sys.stderr,
            )
    return kwargs


def _generate_kwargs(req, seed, prompt):
    """Per-family generate_image kwargs, mirroring each family's CLI call."""
    family = req.get("family", "flux2")
    if family == "flux2":
        if req.get("edit_image_paths"):
            # The edit model takes its references instead of a single img2img source.
            paths = req["edit_image_paths"]
            width, height = req["width"], req["height"]
            if req.get("match_source_dimensions") and paths:
                # The CLI gets this by leaving --width/--height at their "auto"
                # default and resolving against the primary reference; here the
                # size has to be resolved explicitly, from the same image.
                width, height = _resolved_dimensions(paths[0])
            return {
                "seed": seed,
                "prompt": prompt,
                "num_inference_steps": req["steps"],
                "height": height,
                "width": width,
                "guidance": req["guidance"],
                "image_paths": paths,
            }
        return {
            "seed": seed,
            "prompt": prompt,
            "num_inference_steps": req["steps"],
            "height": req["height"],
            "width": req["width"],
            "guidance": req.get("guidance", 1.0),
            "image_path": req.get("image_path"),
            "image_strength": req.get("image_strength"),
            "scheduler": "flow_match_euler_discrete",
        }
    if family == "krea2":
        if req.get("controls"):
            # The hint reaches ONE of two arguments, exactly as on the CLI path: only
            # the user knows whether it is a photo to estimate depth from or a map that
            # already IS depth.
            hint = req["controls"][0]["image_path"]
            precomputed = bool(req.get("depth_is_precomputed"))
            return {
                "seed": seed,
                "prompt": prompt,
                "num_inference_steps": req["steps"],
                "height": req["height"],
                "width": req["width"],
                "guidance": req["guidance"],
                "negative_prompt": req.get("negative_prompt"),
                "image_path": None if precomputed else hint,
                "depth_image_path": hint if precomputed else None,
                "scheduler": req.get("scheduler"),
            }
        return {
            "seed": seed,
            "prompt": prompt,
            "num_inference_steps": req["steps"],
            "height": req["height"],
            "width": req["width"],
            "guidance": req.get("guidance", 1.0),
            "negative_prompt": req.get("negative_prompt"),
            "image_path": req.get("image_path"),
            "image_strength": req.get("image_strength"),
            # None is the CLI's own default, which Krea2 resolves to er_sde.
            "scheduler": req.get("scheduler"),
        }
    if family == "z_image":
        if req.get("controls"):
            from pathlib import Path as _Path

            from mflux.models.z_image.variants.controlnet.control_types import (
                ControlSpec,
                ControlType,
            )

            # ControlNet is guidance-free and takes no img2img reference: the controls
            # ARE the conditioning.
            return {
                "seed": seed,
                "prompt": prompt,
                "num_inference_steps": req["steps"],
                "height": req["height"],
                "width": req["width"],
                "controlnet_strength": req.get("controlnet_strength", 0.8),
                "controls": [
                    ControlSpec(
                        type=ControlType(c["type"]),
                        image_path=_Path(c["image_path"]),
                        strength=c.get("strength", 1.0),
                    )
                    for c in req["controls"]
                ],
            }
        # generate_image resolves guidance=None → 0 for the guidance-free Turbo
        # variant and picks the scheduler per variant, so both are left implicit.
        return {
            "seed": seed,
            "prompt": prompt,
            "num_inference_steps": req["steps"],
            "height": req["height"],
            "width": req["width"],
            "guidance": req.get("guidance"),
            "negative_prompt": req.get("negative_prompt"),
            "image_path": req.get("image_path"),
            "image_strength": req.get("image_strength"),
            # Only when the user picked one. Published mflux has no sigma_schedule
            # parameter at all, and passing it there raises rather than being ignored,
            # so an unasked-for "linear" would break every warm run on that backend.
            **_optional(req, "sigma_schedule"),
        }
    if family == "qwen":
        if _is_edit_variant(req):
            return {
                "seed": seed,
                "prompt": prompt,
                "image_paths": req.get("edit_image_paths") or [],
                "num_inference_steps": req["steps"],
                "height": req["height"],
                "width": req["width"],
                "guidance": req["guidance"],
                "negative_prompt": req.get("negative_prompt"),
            }
        # Qwen-Image txt2img (the only driver-wired variant): CFG + optional img2img.
        return {
            "seed": seed,
            "prompt": prompt,
            "num_inference_steps": req["steps"],
            "height": req["height"],
            "width": req["width"],
            "guidance": req.get("guidance", 3.5),
            "negative_prompt": req.get("negative_prompt"),
            "image_path": req.get("image_path"),
            "image_strength": req.get("image_strength"),
            "scheduler": "linear",
        }
    if family == "mage_flow":
        if _is_edit_variant(req):
            # Sized from the references, so no width/height — --max-size caps the
            # longest edge and the shorter one follows their aspect.
            return {
                "seed": seed,
                "prompt": prompt,
                "image_paths": req.get("edit_image_paths") or [],
                "num_inference_steps": req["steps"],
                "max_size": req.get("max_size"),
                "guidance": req["guidance"],
                "negative_prompt": req.get("negative_prompt"),
                "renormalization": bool(req.get("renormalization")),
            }
        # Mage Flow txt2img (base / RL / Turbo). No img2img. Turbo runs guidance 1.0
        # (no CFG); the RL/base variants use CFG + negative prompt.
        return {
            "seed": seed,
            "prompt": prompt,
            "num_inference_steps": req["steps"],
            "height": req["height"],
            "width": req["width"],
            "guidance": req.get("guidance", 5.0),
            "negative_prompt": req.get("negative_prompt"),
            "scheduler": "mage_flow",
        }
    if family == "fibo":
        if _is_fibo_edit(req):
            # Sized from the source image, exactly as the CLI resolves "--width 0.5x"
            # against it. The edit pipeline has no img2img strength: the image is the
            # conditioning, and the optional mask marks where the edit may land.
            width, height = _fibo_edit_dimensions(req)
            return {
                "seed": seed,
                "prompt": prompt,
                "image_path": req["image_path"],
                "mask_path": req.get("mask_path"),
                "num_inference_steps": req["steps"],
                "height": height,
                "width": width,
                "guidance": req.get("guidance", 1.0),
                "scheduler": "flow_match_euler_discrete",
                "negative_prompt": req.get("negative_prompt"),
            }
        # FIBO txt2img: the prompt is a valid JSON object (plain text is structured
        # by the resident VLM first). generate_image forces guidance 1.0 for Lite.
        return {
            "seed": seed,
            "prompt": prompt,
            "num_inference_steps": req["steps"],
            "height": req["height"],
            "width": req["width"],
            "guidance": req.get("guidance", 5.0),
            "negative_prompt": req.get("negative_prompt"),
            "image_path": req.get("image_path"),
            "image_strength": req.get("image_strength"),
            "scheduler": "flow_match_euler_discrete",
        }
    # ideogram4: the preset defines steps and guidance schedule; prompt is the
    # caption JSON string (or a plain description).
    return {
        "seed": seed,
        "prompt": prompt,
        "height": req["height"],
        "width": req["width"],
        "preset": req.get("preset"),
        "strict_caption_validation": bool(req.get("strict_caption_validation")),
        # Fork-only, and absent from published mflux's signature, so it goes in only
        # when the Settings slider is actually set.
        **_optional(req, "cfg_end"),
    }


def _is_edit_variant(req):
    """True when the app picked an edit checkpoint. Both the model construction and the
    generate kwargs key off THIS, never off the reference list: an edit variant that
    arrived without references would otherwise build the edit class and then be handed
    text-to-image arguments."""
    return "edit" in req.get("model_variant_raw", "")


def _is_fibo_edit(req):
    return "edit" in req.get("model_variant_raw", "")


def _is_fibo_edit_rmbg(req):
    return "rmbg" in req.get("model_variant_raw", "")


def _resolved_dimensions(reference_path, scale=None):
    """Output size derived from a reference image: the whole size, or a fraction of
    it. mflux's own resolver turns that into pixels, snapped the way the CLI does,
    so an app run and a CLI run land on identical dimensions."""
    from mflux.utils.dimension_resolver import DimensionResolver
    from mflux.utils.scale_factor import ScaleFactor

    width = ScaleFactor(value=scale) if scale else ScaleFactor(value=1)
    # Height stays at the "auto" scale of 1 exactly as the CLI leaves it, which the
    # resolver reads as "follow the width's scale" and keeps the aspect exact.
    return DimensionResolver.resolve(
        width=width,
        height=ScaleFactor(value=1),
        reference_image_path=reference_path,
    )


def _fibo_edit_dimensions(req):
    return _resolved_dimensions(req["image_path"], req.get("edit_scale"))


def _fibo_vlm(warm, req):
    """The FIBO-VLM, kept RESIDENT on the warm model. The CLI builds and drops one
    per run (~8 GB each time); here the first run pays that load and every later
    prompt reuses it."""
    vlm = getattr(warm, "fibo_vlm", None)
    if vlm is None:
        from mflux.models.fibo_vlm.model.fibo_vlm import FiboVLM

        emit({"event": "loading", "what": "fibo-vlm"})
        vlm = FiboVLM(quantize=req.get("quantize"))
        warm.fibo_vlm = vlm
    return vlm


def _fibo_json_prompt(warm, req, prompt):
    """FIBO's encoder needs valid JSON. A JSON prompt passes through; a plain-text
    prompt is structured by the FIBO-VLM — kept RESIDENT on the warm model (and the
    result cached per unique prompt) so plain-text FIBO stays warm too: the VLM
    loads once, then both it and the FIBO model are reused across runs."""
    import json

    if prompt is None:
        return prompt
    try:
        json.loads(prompt)
        return prompt  # already JSON — no VLM needed
    except (json.JSONDecodeError, TypeError):
        pass

    cache = getattr(warm, "fibo_json_cache", None)
    if cache is None:
        cache = {}
        warm.fibo_json_cache = cache
    if prompt in cache:
        return cache[prompt]

    structured = _fibo_vlm(warm, req).generate(prompt=prompt, seed=42)
    cache[prompt] = structured
    return structured


def _fibo_edit_json_prompt(warm, req, prompt):
    """The edit models take a JSON prompt carrying an `edit_instruction`, mirroring
    the CLI's resolution: an empty instruction falls back to RMBG's built-in matte
    prompt, JSON is used as-is, and plain language is structured by the VLM AGAINST
    the source image. The structured result is cached per (instruction, image, mask)
    so re-running the same edit at another seed or scale skips the VLM entirely."""
    from mflux.models.fibo.variants.edit.util import (
        FIBO_EDIT_RMBG_DEFAULT_JSON_PROMPT,
        FiboEditUtil,
    )

    text = (prompt or "").strip()
    if not text:
        if not _is_fibo_edit_rmbg(req):
            raise ValueError("FIBO Edit needs an edit instruction.")
        return FiboEditUtil.ensure_edit_instruction(FIBO_EDIT_RMBG_DEFAULT_JSON_PROMPT)

    try:
        return FiboEditUtil.ensure_edit_instruction(text)
    except (TypeError, ValueError):
        pass  # plain language, so the VLM has to structure it

    mask_path = req.get("mask_path")
    key = (text, req["image_path"], mask_path)
    cache = getattr(warm, "fibo_edit_json_cache", None)
    if cache is None:
        cache = {}
        warm.fibo_edit_json_cache = cache
    if key in cache:
        return cache[key]

    from PIL import Image

    from mflux.utils.image_util import ImageUtil

    image = ImageUtil.load_image(req["image_path"])
    if mask_path:
        mask_image = Image.open(mask_path).convert("L")
        if mask_image.size != image.size:
            raise ValueError("Mask and image must have the same size.")
        # mflux's own helper when it is there, so a change on their side reaches us.
        # It is private, though, and a masked edit failing outright over a rename is a
        # worse outcome than doing the same two-line composite here.
        compositor = getattr(FiboEditUtil, "_composite_mask_on_image", None)
        if compositor is not None:
            image = compositor(mask=mask_image, image=image)
        else:
            gray = Image.new("RGB", image.size, (128, 128, 128))
            image = Image.composite(gray, image.convert("RGB"), mask_image.convert("L"))

    structured = _fibo_vlm(warm, req).edit(
        image=image,
        edit_instruction=text,
        use_mask=mask_path is not None,
        seed=42,
    )
    cache[key] = structured
    return structured


def _save_generated(req, image, out):
    """Writes one finished image. RMBG's model output is an alpha matte, so the
    saved image is the source RGB with that matte as its alpha, and the raw matte
    goes to its own file when asked for — the same two artifacts the CLI writes."""
    from mflux.utils.image_util import ImageUtil

    if req.get("family") == "fibo" and _is_fibo_edit_rmbg(req):
        from mflux.models.fibo.variants.edit.util import FiboEditUtil

        rgba = FiboEditUtil.build_rgba_composite_image(req["image_path"], image.image)
        image.save_with_image(path=out["path"], pixel_image=rgba, export_json_metadata=False)
        if out.get("matte_path"):
            image.save(path=out["matte_path"], export_json_metadata=False)
        return
    ImageUtil.save_image(image=image, path=out["path"], export_json_metadata=False)


def _generate_once(req):
    import mlx.core as mx

    from mflux.callbacks.callback_registry import CallbackRegistry
    from mflux.callbacks.instances.stepwise_handler import StepwiseHandler

    if req.get("cache_limit_gb"):
        mx.set_cache_limit(int(req["cache_limit_gb"] * 1e9))

    warm = _load_model(req)
    # VAE tiling is decode-time state hanging off the model, and the model outlives the
    # job, so it is set on every run and cleared when unset — otherwise a tiled job
    # would leave its configuration behind for the next, untiled one.
    _tile = req.get("vae_tile_size")
    if _tile:
        from mflux.models.common.vae.tiling_config import TilingConfig

        warm.model.tiling_config = TilingConfig(vae_decode_tile_size=int(_tile))
    elif hasattr(warm.model, "tiling_config"):
        warm.model.tiling_config = None
    model = warm.model

    model.callbacks = CallbackRegistry()
    model.callbacks.register(_ProgressEmitter(total_steps=req["steps"]))
    if req.get("stepwise_dir"):
        model.callbacks.register(
            StepwiseHandler(
                model=model,
                output_dir=req["stepwise_dir"],
                latent_creator=_latent_creator(req.get("family", "flux2")),
            )
        )

    for out in req["outputs"]:
        prompt = out.get("prompt") or req["prompt"]
        if req.get("family") == "fibo":
            prompt = (
                _fibo_edit_json_prompt(warm, req, prompt)
                if _is_fibo_edit(req)
                else _fibo_json_prompt(warm, req, prompt)
            )
        image = model.generate_image(**_drop_unsupported(model, _generate_kwargs(req, out["seed"], prompt)))
        _save_generated(req, image, out)
        emit({"event": "image", "seed": out["seed"], "path": out["path"]})

    if req.get("te_policy") == "evict":
        warm.evict_text_encoder()
    gc.collect()
    peak_gb = round(mx.get_peak_memory() / 1e9, 2)
    mx.clear_cache()
    emit({"event": "done", "id": req.get("id"), "peak_gb": peak_gb, "memory_gb": _memory_gb()})


def _emit_cancelled(req):
    """Settles an aborted run. The denoise loop's intermediates are dropped, but
    the warm model itself stays resident — that's the whole point of taking the
    cooperative path instead of letting the app kill the process."""
    import mlx.core as mx

    gc.collect()
    mx.clear_cache()
    emit({
        "event": "done",
        "id": req.get("id"),
        "cancelled": True,
        "memory_gb": _memory_gb() if _warm else 0,
    })


def _handle_generate(req):
    global _current_id
    from mflux.utils.exceptions import StopImageGenerationException

    with _state_lock:
        _current_id = req.get("id")
        _cancel.clear()
    try:
        _generate_once(req)
    except StopImageGenerationException:
        _emit_cancelled(req)
    except Exception as first_error:  # noqa: BLE001
        # A warm instance can be stale (e.g. text-encoder component reload
        # failed). Retry exactly once from a cold start before reporting.
        if _warm is None:
            emit({"event": "error", "id": req.get("id"), "message": str(first_error)})
            return
        print(f"warm generate failed ({first_error}); retrying cold", file=sys.stderr)
        _unload("refingerprint")
        try:
            _generate_once(req)
        except StopImageGenerationException:
            _emit_cancelled(req)
        except Exception as retry_error:  # noqa: BLE001
            emit({"event": "error", "id": req.get("id"), "message": str(retry_error)})
    finally:
        with _state_lock:
            _current_id = None
            _cancel.clear()


def _handle_hello():
    try:
        import importlib.metadata

        import mflux  # noqa: F401 — self-test the import inside the venv

        version = importlib.metadata.version("mflux")
    except Exception as exc:  # noqa: BLE001
        emit({"event": "fatal", "message": f"mflux import failed: {exc}"})
        sys.exit(1)
    emit({
        "event": "ready",
        "mflux_version": version,
        "python": sys.version.split()[0],
    })


def _reader():
    """stdin thread: cancel/ping act immediately, everything else queues
    behind the (possibly long-running) generate on the main thread."""
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except json.JSONDecodeError:
            continue
        cmd = req.get("cmd")
        if cmd == "cancel":
            with _state_lock:
                if _current_id is not None and req.get("id") == _current_id:
                    _cancel.set()
        elif cmd == "ping":
            emit({"event": "pong", "loaded": _warm is not None, "memory_gb": _memory_gb() if _warm else 0})
        else:
            _requests.put(req)
    _requests.put({"cmd": "quit"})  # stdin closed — parent app exited


def main():
    threading.Thread(target=_reader, daemon=True).start()
    while True:
        req = _requests.get()
        cmd = req.get("cmd")
        if cmd == "hello":
            _handle_hello()
        elif cmd == "generate":
            _handle_generate(req)
        elif cmd == "unload":
            _unload(req.get("reason", "eject"))
        elif cmd == "quit":
            return


if __name__ == "__main__":
    main()
