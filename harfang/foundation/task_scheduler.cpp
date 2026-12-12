// HARFANG(R) Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#include "foundation/task_scheduler.h"

namespace hg {

TaskScheduler::TaskScheduler(size_t worker_count, size_t queue_capacity) : queue_capacity(queue_capacity) {
	workers.reserve(worker_count);
	try {
		for (size_t i = 0; i < worker_count; ++i)
			workers.emplace_back([this] { Work(); });
	} catch (...) {
		Stop();
		throw;
	}
}

TaskScheduler::~TaskScheduler() { Stop(); }

bool TaskScheduler::Submit(std::function<void()> task) {
	{
		std::lock_guard<std::mutex> lock(mutex);
		if (!task || stopping || workers.empty() || queue.size() >= queue_capacity)
			return false;
		queue.push_back(std::move(task));
	}
	ready.notify_one();
	return true;
}

void TaskScheduler::Work() {
	for (;;) {
		std::function<void()> task;
		{
			std::unique_lock<std::mutex> lock(mutex);
			ready.wait(lock, [this] { return stopping || !queue.empty(); });
			if (queue.empty())
				return;
			task = std::move(queue.front());
			queue.pop_front();
		}
		task(); // The submitting service translates task failures at its boundary.
	}
}

void TaskScheduler::Stop() {
	{
		std::lock_guard<std::mutex> lock(mutex);
		stopping = true;
	}
	ready.notify_all();
	for (auto &worker : workers)
		worker.join();
}

} // namespace hg
