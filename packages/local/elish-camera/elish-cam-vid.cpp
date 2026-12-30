// SPDX-License-Identifier: GPL-2.0-only
// Raw XRGB8888 frame source over libcamera for elish-cam-record.
// Writes tightly packed BGRA/XRGB frames to stdout, one per libcamera frame,
// and periodic real-FPS JSON stats to stderr (so stdout stays pure video).

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <iostream>
#include <memory>
#include <mutex>
#include <sys/mman.h>
#include <sys/ioctl.h>
#include <linux/dma-buf.h>
#include <string>
#include <thread>
#include <vector>

#include <libcamera/camera.h>
#include <libcamera/camera_manager.h>
#include <libcamera/controls.h>
#include <libcamera/framebuffer.h>
#include <libcamera/framebuffer_allocator.h>
#include <libcamera/request.h>
#include <libcamera/stream.h>
#include <libcamera/libcamera.h>
#include <libcamera/property_ids.h>

using namespace libcamera;

static std::atomic<bool> g_stop{ false };
static void onSignal(int) { g_stop.store(true); }

namespace {

struct FrameSlot {
	std::vector<uint8_t> data;
};

class VideoSource {
public:
	~VideoSource() { stop(); }

	bool init(bool rear, uint32_t w, uint32_t h, int fps)
	{
		if (fps >= 50)
			setenv("ELISH_CAM_FPS", "60", 1);

		cm_ = std::make_unique<CameraManager>();
		if (cm_->start() != 0) {
			fprintf(stderr, "{\"event\":\"error\",\"msg\":\"CameraManager start failed\"}\n");
			return false;
		}
		for (const auto &cam : cm_->cameras()) {
			auto loc = cam->properties().get(properties::Location);
			if (!loc)
				continue;
			if (*loc == properties::CameraLocationBack && rearId_.empty())
				rearId_ = cam->id();
			else if (*loc == properties::CameraLocationFront && frontId_.empty())
				frontId_ = cam->id();
		}
		const std::string &id = rear ? rearId_ : frontId_;
		if (id.empty()) {
			fprintf(stderr, "{\"event\":\"error\",\"msg\":\"requested camera not found\"}\n");
			return false;
		}
		cam_ = cm_->get(id);
		if (!cam_ || cam_->acquire() != 0) {
			fprintf(stderr, "{\"event\":\"error\",\"msg\":\"camera acquire failed\"}\n");
			return false;
		}
		rear_ = rear;
		rotation_ = cam_->properties().get(properties::Rotation).value_or(0);

		auto cfg = cam_->generateConfiguration({ StreamRole::VideoRecording });
		if (!cfg || cfg->empty())
			cfg = cam_->generateConfiguration({ StreamRole::Viewfinder });
		if (!cfg || cfg->empty()) {
			fprintf(stderr, "{\"event\":\"error\",\"msg\":\"generateConfiguration failed\"}\n");
			return false;
		}
		StreamConfiguration &sc = cfg->at(0);
		sc.pixelFormat = formats::XRGB8888;
		sc.size = Size{ w, h };
		sc.bufferCount = 8;
		CameraConfiguration::Status st = cfg->validate();
		if (st == CameraConfiguration::Invalid) {
			fprintf(stderr, "{\"event\":\"error\",\"msg\":\"validate returned Invalid\"}\n");
			return false;
		}
		if (cam_->configure(cfg.get()) != 0) {
			fprintf(stderr, "{\"event\":\"error\",\"msg\":\"camera configure failed\"}\n");
			return false;
		}
		w_ = sc.size.width;
		h_ = sc.size.height;
		stride_ = sc.stride;
		frameBytes_ = static_cast<size_t>(w_) * h_ * 4;
		stream_ = sc.stream();

		allocator_ = std::make_unique<FrameBufferAllocator>(cam_);
		if (allocator_->allocate(stream_) < 0) {
			fprintf(stderr, "{\"event\":\"error\",\"msg\":\"allocate failed\"}\n");
			return false;
		}
		// Pre-allocate ring buffer slots.
		slots_.resize(24);
		for (size_t i = 0; i < slots_.size(); i++) {
			slots_[i].data.resize(frameBytes_);
			freeSlots_.push_back(static_cast<int>(i));
		}

		cam_->requestCompleted.connect(this, &VideoSource::onComplete);
		ControlList ctrls;
		if (rear_)
			ctrls.set(controls::AfMode, controls::AfModeContinuous);
		if (cam_->start(&ctrls) != 0) {
			fprintf(stderr, "{\"event\":\"error\",\"msg\":\"camera start failed\"}\n");
			return false;
		}
		for (size_t i = 0; i < allocator_->buffers(stream_).size(); i++) {
			auto req = cam_->createRequest();
			req->addBuffer(stream_, allocator_->buffers(stream_)[i].get());
			requests_.push_back(std::move(req));
			cam_->queueRequest(requests_.back().get());
		}
		fprintf(stderr, "{\"event\":\"started\",\"camera\":\"%s\",\"width\":%u,\"height\":%u,\"stride\":%u,\"rotation\":%d}\n",
			rear ? "rear" : "front", w_, h_, stride_, rotation_);
		return true;
	}

	void run(double durationSec)
	{
		auto t0 = std::chrono::steady_clock::now();
		auto lastReport = t0;
		uint64_t lastCount = 0;
		while (!g_stop.load()) {
			if (durationSec > 0) {
				double el = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
				if (el >= durationSec)
					break;
			}
			// Drain ready queue into stdout.
			{
				std::unique_lock<std::mutex> lk(mtx_);
				cv_.wait_for(lk, std::chrono::milliseconds(50), [&] { return !queue_.empty() || g_stop.load(); });
				while (!queue_.empty()) {
					int idx = queue_.front();
					queue_.pop_front();
					lk.unlock();
					fwrite(slots_[idx].data.data(), 1, frameBytes_, stdout);
					fflush(stdout);
					// Return slot to free pool after write
					lk.lock();
					freeSlots_.push_back(idx);
				}
			}
			auto now = std::chrono::steady_clock::now();
			double sinceRep = std::chrono::duration<double>(now - lastReport).count();
			if (sinceRep >= 1.0) {
				uint64_t total = produced_.load();
				fprintf(stderr, "{\"event\":\"fps\",\"sec\":%.2f,\"fps\":%.2f,\"frames\":%llu}\n",
					std::chrono::duration<double>(now - t0).count(),
					(total - lastCount) / sinceRep, (unsigned long long)total);
				fflush(stderr);
				lastCount = total;
				lastReport = now;
			}
		}
		fflush(stdout);
		fprintf(stderr, "{\"event\":\"done\",\"total_frames\":%llu}\n", (unsigned long long)produced_.load());
	}

	void stop()
	{
		// Idempotent teardown: main() calls stop() explicitly and ~VideoSource() calls it again.
		// Previously cam_/cm_ were reset before requests_/allocator_ released their references,
		// so ~FrameBufferAllocator dropped the last Camera reference after CameraManager::stop()
		// -> Object::deleteLater() -> Thread::postMessage() on an exited thread -> SIGSEGV (rc=139).
		if (stopped_.exchange(true))
			return;
		streamingFlag_.store(false);
		if (cam_) {
			cam_->requestCompleted.disconnect(this, &VideoSource::onComplete);
			cam_->stop();
		}
		// Release in dependency order while CameraManager is still running:
		// requests -> FrameBufferAllocator (frees stream buffers) -> release/reset Camera -> stop CameraManager.
		requests_.clear();
		if (allocator_) {
			if (stream_ && allocator_->allocated())
				allocator_->free(stream_);
			allocator_.reset();
		}
		if (cam_) {
			cam_->release();
			cam_.reset();
		}
		if (cm_) {
			cm_->stop();
			cm_.reset();
		}
	}

private:
	void rotate180(uint8_t *buf)
	{
		// Rotate XRGB 32bpp image 180 degrees in place (pixel swap).
		const size_t n = static_cast<size_t>(w_) * h_;
		for (size_t i = 0, j = n - 1; i < j; i++, j--) {
			uint32_t a, b;
			memcpy(&a, buf + i * 4, 4);
			memcpy(&b, buf + j * 4, 4);
			memcpy(buf + i * 4, &b, 4);
			memcpy(buf + j * 4, &a, 4);
		}
	}

	void onComplete(Request *req)
	{
		if (req->status() == Request::RequestCancelled || !streamingFlag_)
			return;
		FrameBuffer *fb = req->buffers().at(stream_);
		const auto &pl = fb->planes()[0];
		// Map dmabuf via mmap using libcamera helper-free mmap
		int fd = pl.fd.get();
		size_t len = pl.length;
		dma_buf_sync s{ DMA_BUF_SYNC_START | DMA_BUF_SYNC_READ };
		(void)ioctl(fd, DMA_BUF_IOCTL_SYNC, &s);
		void *ptr = mmap(nullptr, len, PROT_READ, MAP_SHARED, fd, pl.offset);
		if (ptr != MAP_FAILED) {
			int idx = -1;
			{
				std::lock_guard<std::mutex> lk(mtx_);
				if (!freeSlots_.empty()) {
					idx = freeSlots_.front();
					freeSlots_.pop_front();
				}
			}
			if (idx >= 0) {
				uint8_t *dst = slots_[idx].data.data();
				const uint8_t *src = static_cast<const uint8_t *>(ptr);
				if (stride_ == w_ * 4) {
					memcpy(dst, src, frameBytes_);
				} else {
					for (uint32_t y = 0; y < h_; y++)
						memcpy(dst + y * w_ * 4, src + y * stride_, w_ * 4);
				}
				if (rotation_ == 180)
					rotate180(dst);
				{
					std::lock_guard<std::mutex> lk(mtx_);
					queue_.push_back(idx);
				}
				produced_++;
				cv_.notify_one();
			}
			munmap(ptr, len);
		}
		dma_buf_sync e{ DMA_BUF_SYNC_END | DMA_BUF_SYNC_READ };
		(void)ioctl(fd, DMA_BUF_IOCTL_SYNC, &e);
		req->reuse(Request::ReuseBuffers);
		if (streamingFlag_.load())
			cam_->queueRequest(req);
	}

public:
	// streamingFlag_ must be true before start/queue.
	std::atomic<bool> streamingFlag_{ true };

private:
	std::unique_ptr<CameraManager> cm_;
	std::string rearId_, frontId_;
	std::shared_ptr<Camera> cam_;
	std::unique_ptr<FrameBufferAllocator> allocator_;
	std::vector<std::unique_ptr<Request>> requests_;
	Stream *stream_ = nullptr;
	uint32_t w_ = 1920, h_ = 1080, stride_ = 7680, rotation_ = 0;
	bool rear_ = true;
	bool started_ = true;
	std::atomic<bool> stopped_{ false };
	size_t frameBytes_ = 0;

	std::mutex mtx_;
	std::condition_variable cv_;
	std::vector<FrameSlot> slots_;
	std::deque<int> queue_, freeSlots_;
	std::atomic<uint64_t> produced_{ 0 };
};

} // namespace

int main(int argc, char **argv)
{
	bool rear = true;
	uint32_t w = 1920, h = 1080;
	int fps = 60;
	double duration = 0.0;
	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		if (a == "--camera" && i + 1 < argc)
			rear = std::string(argv[++i]) != "front";
		else if (a == "--width" && i + 1 < argc)
			w = atoi(argv[++i]);
		else if (a == "--height" && i + 1 < argc)
			h = atoi(argv[++i]);
		else if (a == "--fps" && i + 1 < argc)
			fps = atoi(argv[++i]);
		else if (a == "--duration" && i + 1 < argc)
			duration = atof(argv[++i]);
	}
	signal(SIGTERM, onSignal);
	signal(SIGINT, onSignal);

	VideoSource vs;
	if (!vs.init(rear, w, h, fps))
		return 1;
	vs.run(duration);
	vs.stop();
	return 0;
}
