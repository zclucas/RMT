#pragma once
// 像素匹配失败且开启自适应时的补充：用固定的 MobileNetV2 前几层
// （步长 8、32 维）做一次样本特征相关。模型缺失或推理失败时直接放弃，
// 调用方仍得到「没找到」。
#include <opencv2/dnn.hpp>
#include <opencv2/imgproc.hpp>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <mutex>
#include <string>
#include <vector>
#include <windows.h>
#ifdef min
#undef min
#endif
#ifdef max
#undef max
#endif

namespace rmt_feature {

inline constexpr int kStride = 8;

struct Feat {
	int channels = 0;
	int rows = 0;
	int cols = 0;
	std::vector<float> data;

	cv::Mat plane(int channel) const {
		return cv::Mat(rows, cols, CV_32F,
			const_cast<float*>(data.data() + static_cast<size_t>(channel) * rows * cols));
	}
};

inline std::wstring& modelOverride() {
	static std::wstring path;
	return path;
}

inline void setModelFile(const std::wstring& path) {
	modelOverride() = path;
}

inline std::wstring resolveModelFile() {
	if (!modelOverride().empty())
		return modelOverride();
	wchar_t buffer[MAX_PATH] = {};
	HMODULE module = nullptr;
	if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS
		| GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
		reinterpret_cast<LPCWSTR>(&resolveModelFile), &module))
		return L"";
	const DWORD length = GetModuleFileNameW(module, buffer, MAX_PATH);
	if (length == 0 || length >= MAX_PATH)
		return L"";
	std::wstring dir(buffer, length);
	const size_t slash = dir.find_last_of(L"\\/");
	if (slash == std::wstring::npos)
		return L"";
	dir.erase(slash);
	const std::wstring beside = dir + L"\\feat_s8.onnx";
	if (GetFileAttributesW(beside.c_str()) != INVALID_FILE_ATTRIBUTES)
		return beside;
	const size_t parent = dir.find_last_of(L"\\/");
	if (parent == std::wstring::npos)
		return L"";
	return dir.substr(0, parent) + L"\\models\\feat_s8.onnx";
}

inline bool readAll(const std::wstring& path, std::vector<uchar>& bytes) {
	FILE* file = nullptr;
	if (_wfopen_s(&file, path.c_str(), L"rb") != 0 || file == nullptr)
		return false;
	if (fseek(file, 0, SEEK_END) != 0) {
		fclose(file);
		return false;
	}
	const long size = ftell(file);
	if (size <= 0 || fseek(file, 0, SEEK_SET) != 0) {
		fclose(file);
		return false;
	}
	bytes.resize(static_cast<size_t>(size));
	const size_t got = fread(bytes.data(), 1, bytes.size(), file);
	fclose(file);
	return got == bytes.size();
}

inline cv::dnn::Net& network(bool& ready) {
	static cv::dnn::Net net;
	static bool loaded = false;
	static bool ok = false;
	if (!loaded) {
		loaded = true;
		try {
			std::vector<uchar> bytes;
			const std::wstring path = resolveModelFile();
			if (!path.empty() && readAll(path, bytes)) {
				net = cv::dnn::readNetFromONNX(bytes);
				ok = !net.empty();
				if (ok) {
					net.setPreferableBackend(cv::dnn::DNN_BACKEND_OPENCV);
					net.setPreferableTarget(cv::dnn::DNN_TARGET_CPU);
				}
			}
		} catch (const cv::Exception&) {
			ok = false;
		}
	}
	ready = ok;
	return net;
}

inline cv::Mat asBgr(const cv::Mat& src) {
	cv::Mat dst;
	if (src.channels() == 4)
		cv::cvtColor(src, dst, cv::COLOR_BGRA2BGR);
	else if (src.channels() == 1)
		cv::cvtColor(src, dst, cv::COLOR_GRAY2BGR);
	else
		dst = src;
	return dst;
}

inline cv::Mat asGray(const cv::Mat& src) {
	cv::Mat dst;
	if (src.channels() == 4)
		cv::cvtColor(src, dst, cv::COLOR_BGRA2GRAY);
	else if (src.channels() == 3)
		cv::cvtColor(src, dst, cv::COLOR_BGR2GRAY);
	else
		dst = src;
	return dst;
}

inline cv::Mat edgeMag(const cv::Mat& gray) {
	cv::Mat smooth, gx, gy, ax, ay, result;
	cv::GaussianBlur(gray, smooth, cv::Size(3, 3), 0);
	cv::Sobel(smooth, gx, CV_16S, 1, 0, 3);
	cv::Sobel(smooth, gy, CV_16S, 0, 1, 3);
	cv::convertScaleAbs(gx, ax);
	cv::convertScaleAbs(gy, ay);
	cv::addWeighted(ax, 0.5, ay, 0.5, 0, result);
	return result;
}

inline bool colorsClose(const cv::Mat& patch, const cv::Mat& target, const cv::Mat& mask, int threshold) {
	cv::Mat diff;
	cv::absdiff(patch, target, diff);
	cv::Scalar mean, deviation;
	cv::meanStdDev(diff, mean, deviation, mask);
	const double tolerance = (100 - threshold) * 2.55;
	for (int c = 0; c < target.channels(); ++c) {
		if (mean[c] * mean[c] + deviation[c] * deviation[c] > tolerance * tolerance + 1e-6)
			return false;
	}
	return true;
}

inline cv::Mat gray3(const cv::Mat& src) {
	cv::Mat bgr, gray, out;
	if (src.channels() == 4)
		cv::cvtColor(src, bgr, cv::COLOR_BGRA2BGR);
	else if (src.channels() == 1)
		cv::cvtColor(src, bgr, cv::COLOR_GRAY2BGR);
	else
		bgr = src;
	cv::cvtColor(bgr, gray, cv::COLOR_BGR2GRAY);
	cv::cvtColor(gray, out, cv::COLOR_GRAY2BGR);
	return out;
}

inline cv::Mat padStride(const cv::Mat& src) {
	const int width = (kStride - src.cols % kStride) % kStride;
	const int height = (kStride - src.rows % kStride) % kStride;
	if (width == 0 && height == 0)
		return src;
	cv::Mat out;
	cv::copyMakeBorder(src, out, 0, height, 0, width, cv::BORDER_REPLICATE);
	return out;
}

inline bool extract(cv::dnn::Net& net, const cv::Mat& bgr, Feat& feat) {
	cv::Mat blob = cv::dnn::blobFromImage(padStride(bgr), 1.0, cv::Size(), cv::Scalar(), true, false);
	net.setInput(blob);
	cv::Mat out = net.forward();
	if (out.empty() || out.dims != 4 || out.size[0] != 1)
		return false;
	feat.channels = out.size[1];
	feat.rows = out.size[2];
	feat.cols = out.size[3];
	if (feat.channels <= 0 || feat.rows <= 0 || feat.cols <= 0)
		return false;
	out = out.reshape(1, 1);
	feat.data.assign(out.ptr<float>(), out.ptr<float>() + out.total());
	for (int y = 0; y < feat.rows; ++y) {
		for (int x = 0; x < feat.cols; ++x) {
			double sum = 0;
			for (int c = 0; c < feat.channels; ++c) {
				const float value = feat.data[(static_cast<size_t>(c) * feat.rows + y) * feat.cols + x];
				sum += static_cast<double>(value) * value;
			}
			const float inv = static_cast<float>(1.0 / std::sqrt(std::max(sum, 1e-12)));
			for (int c = 0; c < feat.channels; ++c)
				feat.data[(static_cast<size_t>(c) * feat.rows + y) * feat.cols + x] *= inv;
		}
	}
	return true;
}

inline double cosineRequired(int threshold) {
	const double similar = std::max(0, std::min(100, threshold));
	const double score = 0.40 + (similar - 70.0) * (0.15 / 20.0);
	return std::max(0.35, std::min(0.80, score));
}

inline cv::Mat cosineMap(const Feat& scene, const Feat& templ) {
	if (templ.rows > scene.rows || templ.cols > scene.cols || templ.rows < 2 || templ.cols < 2)
		return {};
	cv::Mat score = cv::Mat::zeros(scene.rows - templ.rows + 1, scene.cols - templ.cols + 1, CV_32F);
	const int channels = std::min(scene.channels, templ.channels);
	for (int c = 0; c < channels; ++c) {
		cv::Mat part;
		cv::matchTemplate(scene.plane(c), templ.plane(c), part, cv::TM_CCORR);
		score += part;
	}
	score /= static_cast<float>(templ.rows * templ.cols);
	cv::patchNaNs(score, -1);
	return score;
}

struct Hit {
	double centerX = 0;
	double centerY = 0;
	double score = 0;
	double scale = 1;
};

inline void refineEdges(const cv::Mat& captured, const cv::Mat& tpl, double scale, double& centerX, double& centerY) {
	const int width = std::max(1, static_cast<int>(std::lround(tpl.cols * scale)));
	const int height = std::max(1, static_cast<int>(std::lround(tpl.rows * scale)));
	if (width < 8 || height < 8)
		return;
	const int left = static_cast<int>(std::lround(centerX - width / 2.0));
	const int top = static_cast<int>(std::lround(centerY - height / 2.0));
	const int margin = 12;
	const int x0 = std::max(0, left - margin);
	const int y0 = std::max(0, top - margin);
	const int x1 = std::min(captured.cols, left + width + margin);
	const int y1 = std::min(captured.rows, top + height + margin);
	if (x1 - x0 < width || y1 - y0 < height)
		return;
	cv::Mat templGray;
	cv::resize(asGray(tpl), templGray, cv::Size(width, height), 0, 0,
		scale < 1.0 ? cv::INTER_AREA : cv::INTER_LINEAR);
	const cv::Mat sceneEdge = edgeMag(asGray(captured(cv::Rect(x0, y0, x1 - x0, y1 - y0))));
	const cv::Mat templEdge = edgeMag(templGray);
	if (templEdge.cols > sceneEdge.cols || templEdge.rows > sceneEdge.rows)
		return;
	cv::Mat scores;
	cv::matchTemplate(sceneEdge, templEdge, scores, cv::TM_CCOEFF_NORMED);
	cv::patchNaNs(scores, -1);
	double best = -1;
	cv::Point where;
	cv::minMaxLoc(scores, nullptr, &best, nullptr, &where);
	if (best < 0.45)
		return;
	centerX = x0 + where.x + width / 2.0;
	centerY = y0 + where.y + height / 2.0;
}

inline bool colorOk(const cv::Mat& captured, const cv::Mat& tpl, int threshold, double scale, double centerX, double centerY) {
	const int width = std::max(1, static_cast<int>(std::lround(tpl.cols * scale)));
	const int height = std::max(1, static_cast<int>(std::lround(tpl.rows * scale)));
	const int left = static_cast<int>(std::lround(centerX - width / 2.0));
	const int top = static_cast<int>(std::lround(centerY - height / 2.0));
	if (left < 0 || top < 0 || left + width > captured.cols || top + height > captured.rows)
		return false;
	cv::Mat target = asBgr(tpl);
	cv::resize(target, target, cv::Size(width, height), 0, 0, scale < 1.0 ? cv::INTER_AREA : cv::INTER_LINEAR);
	cv::Mat mask;
	if (tpl.channels() == 4) {
		cv::extractChannel(tpl, mask, 3);
		cv::threshold(mask, mask, 0, 255, cv::THRESH_BINARY);
		cv::resize(mask, mask, cv::Size(width, height), 0, 0, cv::INTER_NEAREST);
		if (cv::countNonZero(mask) == 0 || static_cast<size_t>(cv::countNonZero(mask)) == mask.total())
			mask.release();
	}
	const cv::Mat patch = asBgr(captured(cv::Rect(left, top, width, height)));
	return colorsClose(patch, target, mask, threshold);
}

inline std::uint64_t fileStamp(const char* path) {
	if (path == nullptr || path[0] == '\0')
		return 0;
	WIN32_FILE_ATTRIBUTE_DATA info;
	if (!GetFileAttributesExA(path, GetFileExInfoStandard, &info))
		return 0;
	ULARGE_INTEGER value;
	value.LowPart = info.ftLastWriteTime.dwLowDateTime;
	value.HighPart = info.ftLastWriteTime.dwHighDateTime;
	return value.QuadPart;
}

inline const Feat* cachedTemplate(cv::dnn::Net& net, const char* cacheKey, const cv::Mat& gray, int width, int height) {
	struct Entry {
		std::string key;
		Feat feat;
	};
	static std::vector<Entry> entries;
	std::string key;
	if (cacheKey != nullptr && cacheKey[0] != '\0')
		key = std::string(cacheKey) + "|" + std::to_string(fileStamp(cacheKey)) + "|" + std::to_string(width) + "x" + std::to_string(height);
	if (!key.empty()) {
		for (const Entry& entry : entries)
			if (entry.key == key)
				return &entry.feat;
	}
	cv::Mat resized;
	cv::resize(gray, resized, cv::Size(width, height), 0, 0, cv::INTER_AREA);
	Feat feat;
	if (!extract(net, resized, feat))
		return nullptr;
	if (key.empty()) {
		entries.insert(entries.begin(), {"", std::move(feat)});
		if (entries.size() > 8)
			entries.pop_back();
		return &entries.front().feat;
	}
	entries.insert(entries.begin(), {key, std::move(feat)});
	if (entries.size() > 8)
		entries.pop_back();
	return &entries.front().feat;
}

struct FeatTrace {
	double sceneMs = 0;
	double templMs = 0;
	double mapMs = 0;
	double refineMs = 0;
	int scales = 0;
	int code = 0;
};
inline FeatTrace& lastFeatTrace() {
	static thread_local FeatTrace trace;
	return trace;
}
inline double tickMs(double start) {
	return (cv::getTickCount() - start) / cv::getTickFrequency() * 1000.0;
}

inline bool find(const cv::Mat& captured, const cv::Mat& tpl, int threshold, bool colorMatch, const char* cacheKey, cv::Point* outPoint) {
	auto& trace = lastFeatTrace();
	trace = {};
	if (outPoint == nullptr || captured.empty() || tpl.empty())
		return false;
	if (std::min(tpl.cols, tpl.rows) < 48) {
		trace.code = 3;
		return false;
	}
	static std::mutex guard;
	std::lock_guard<std::mutex> lock(guard);
	try {
		bool ready = false;
		cv::dnn::Net& net = network(ready);
		if (!ready) {
			trace.code = 4;
			return false;
		}

		double sceneScale = 1.0;
		const int longSide = std::max(captured.cols, captured.rows);
		const int shortTemplate = std::min(tpl.cols, tpl.rows);
		if (longSide > 640) {
			sceneScale = 640.0 / longSide;
			if (shortTemplate * sceneScale < 32.0) {
				sceneScale = 32.0 / shortTemplate;
				if (longSide * sceneScale > 1600.0) {
					trace.code = 5;
					return false;
				}
			}
		}
		const int sceneWidth = std::max(kStride, static_cast<int>(std::lround(captured.cols * sceneScale)));
		const int sceneHeight = std::max(kStride, static_cast<int>(std::lround(captured.rows * sceneScale)));
		const double mapX = static_cast<double>(sceneWidth) / captured.cols;
		const double mapY = static_cast<double>(sceneHeight) / captured.rows;
		cv::Mat sceneGray;
		cv::resize(gray3(captured), sceneGray, cv::Size(sceneWidth, sceneHeight), 0, 0,
			sceneScale < 1.0 ? cv::INTER_AREA : cv::INTER_LINEAR);
		Feat sceneFeat;
		double mark = cv::getTickCount();
		if (!extract(net, sceneGray, sceneFeat)) {
			trace.code = 6;
			return false;
		}
		trace.sceneMs = tickMs(mark);

		const cv::Mat templGray = gray3(tpl);
		const double required = cosineRequired(threshold);
		const double scales[] = {1.0, 1.25, 0.8, 1.5, 0.6667, 1.75, 0.5714, 2.0, 0.5};
		std::vector<Hit> hits;
		for (double scale : scales) {
			const int width = static_cast<int>(std::lround(tpl.cols * scale * mapX));
			const int height = static_cast<int>(std::lround(tpl.rows * scale * mapY));
			if (width < 32 || height < 32 || width > sceneWidth || height > sceneHeight)
				continue;
			mark = cv::getTickCount();
			const Feat* templFeat = cachedTemplate(net, cacheKey, templGray, width, height);
			trace.templMs += tickMs(mark);
			++trace.scales;
			if (templFeat == nullptr)
				continue;
			mark = cv::getTickCount();
			const cv::Mat scores = cosineMap(sceneFeat, *templFeat);
			trace.mapMs += tickMs(mark);
			if (scores.empty())
				continue;
			for (int y = 0; y < scores.rows; ++y) {
				const float* row = scores.ptr<float>(y);
				for (int x = 0; x < scores.cols; ++x) {
					const float score = row[x];
					if (score < required)
						continue;
					bool peak = true;
					for (int dy = -1; dy <= 1 && peak; ++dy) {
						for (int dx = -1; dx <= 1; ++dx) {
							if (dx == 0 && dy == 0)
								continue;
							const int ny = y + dy, nx = x + dx;
							if (ny < 0 || nx < 0 || ny >= scores.rows || nx >= scores.cols)
								continue;
							if (scores.at<float>(ny, nx) > score)
								peak = false;
						}
					}
					if (!peak)
						continue;
					hits.push_back({
						(x * kStride + width / 2.0) / mapX,
						(y * kStride + height / 2.0) / mapY,
						score, scale
					});
				}
			}
		}
		if (hits.empty()) {
			trace.code = 2;
			return false;
		}
		std::sort(hits.begin(), hits.end(), [](const Hit& a, const Hit& b) { return a.score > b.score; });
		const double suppress = 0.45 * std::min(tpl.cols, tpl.rows);
		std::vector<Hit> kept;
		for (Hit& hit : hits) {
			mark = cv::getTickCount();
			refineEdges(captured, tpl, hit.scale, hit.centerX, hit.centerY);
			trace.refineMs += tickMs(mark);
			bool duplicate = false;
			for (const Hit& other : kept) {
				const double dx = hit.centerX - other.centerX;
				const double dy = hit.centerY - other.centerY;
				if (dx * dx + dy * dy < suppress * suppress) {
					duplicate = true;
					break;
				}
			}
			if (!duplicate)
				kept.push_back(hit);
		}
		std::sort(kept.begin(), kept.end(), [](const Hit& a, const Hit& b) {
			return a.centerY != b.centerY ? a.centerY < b.centerY : a.centerX < b.centerX;
		});
		for (const Hit& hit : kept) {
			if (colorMatch && !colorOk(captured, tpl, threshold, hit.scale, hit.centerX, hit.centerY))
				continue;
			outPoint->x = static_cast<int>(std::lround(hit.centerX - tpl.cols / 2.0));
			outPoint->y = static_cast<int>(std::lround(hit.centerY - tpl.rows / 2.0));
			trace.code = 1;
			return true;
		}
		trace.code = 2;
		return false;
	} catch (const cv::Exception&) {
		trace.code = 6;
		return false;
	} catch (...) {
		trace.code = 6;
		return false;
	}
}

}
